`timescale 1ns / 1ps
//
// vibrato.sv
//
// A vibrato for guitar, in the spirit of the Boss VB-2: the signal goes through a
// short delay whose length an LFO swings smoothly up and down, and only the
// delayed signal comes out. A delay that is getting longer plays back slightly
// slow (flat); one getting shorter plays back fast (sharp). So the pitch wavers,
// with no dry signal to beat against, which is what makes it vibrato rather than
// chorus.
//
//   x --> delay line, 512 samples --> tap at 0.5 ms + depth * (1 + lfo) --> y
//
// The knobs (vibrato_top slices the bus; effects/vibrato/effect.json has the units):
//   rate    LFO speed, 0.01 Hz steps
//   depth   the swing either side of the centre delay, 0.01 ms steps, 0..5 ms
//
// The LFO's shape matters here, unlike in the flanger. The pitch follows the
// slope of the delay, so a triangle LFO would make the pitch jump between two
// values. This one is a parabolic sine: 4p(1 - p) on each half cycle, within
// 6% of a true sine, with a continuous slope, so the pitch glides. It needs one
// multiply and no table.
//
// Pitch swing: the pitch follows the delay's slope, which peaks at 8 * rate *
// depth for a parabolic sine (a true sine's would be 2 pi). Rate 5 Hz with depth
// 1 ms swings +-4%, about two thirds of a semitone: a classic vibrato.
//
// Timing: 8 clocks per sample, of the 256 the chain shares. The tap is always at
// least 0.5 ms behind the write, so the line is a simple dual-port RAM.
//
module vibrato (
    input  logic                            clk,
    input  logic                            rst_n,
    input  logic signed [23:0]              sample_in,
    input  logic                            sample_in_valid,
    input  logic [15:0]                     rate,      // 0.01 Hz steps
    input  logic [15:0]                     depth,     // 0.01 ms steps

    output logic signed [23:0]              sample_out,
    output logic                            sample_out_valid
);

    // ---------------------------------------------------------------- sizing

    // 0.5 ms + 2 * 5 ms is 504 samples; a power of two above that wraps the
    // circular address by truncation.
    localparam int BUF_LEN   = 512;
    localparam int ADDR_W    = $clog2(BUF_LEN);
    localparam int FRAC_BITS = 12;                  // the delay in Q12 samples
    localparam int DELAY_W   = ADDR_W + FRAC_BITS;

    // The centre's floor: 0.5 ms = 24 samples, so the tap never nears the write.
    localparam int BASE_Q = 24 << FRAC_BITS;
    // 0.01 ms is 0.48 samples at 48 kHz: 0.48 * 4096 = 1966.08 in Q12.
    localparam int DEPTH_Q12_PER_UNIT = 1966;
    localparam int MAX_DELAY_Q = (BUF_LEN - 2) << FRAC_BITS;

    // The phase step per 0.01 Hz: 2^40 / (100 * 48000) = 229065, so the rate's
    // rounding is 3.4e-7; the phase is the top 32 bits of a 40-bit accumulator.
    localparam int PHASE_INC_PER_CHZ_Q8 = 229065;

    // --------------------------------------------------------- the delay line

    // LUT RAM, not block RAM: the delay effect's 1 s line and the reverb already
    // use all 60 RAMB36, and 512 x 24 bits is about 200 LUTs.
    (* ram_style = "distributed" *)
    logic signed [23:0] line_mem [0:BUF_LEN-1];

    initial begin
        for (int i = 0; i < BUF_LEN; i++)
            line_mem[i] = 24'sd0;
    end

    logic [ADDR_W-1:0]  wr_addr = '0;
    logic [ADDR_W-1:0]  rd_addr = '0;
    logic signed [23:0] rd_data = '0;
    logic               line_we = 1'b0;
    logic signed [23:0] x       = '0;      // the sample being processed

    always_ff @(posedge clk) begin
        if (line_we) line_mem[wr_addr] <= x;
        rd_data <= line_mem[rd_addr];
    end

    // ------------------------------------------------------------------- LFO

    logic [39:0] phase_acc = '0;
    logic [31:0] phase;
    logic [39:0] phase_inc;
    assign phase     = phase_acc[39:8];
    assign phase_inc = 40'(rate) * 40'(PHASE_INC_PER_CHZ_Q8);

    // A parabolic sine: on each half cycle, 4p(1 - p) with p = 0..1 there, so
    // 0 up to 1 and back. Here p is Q16 and the result Q16 (65536 = 1.0). The
    // first half is positive, the second negative; (1 + lfo) is then 0..2.
    logic [15:0] p;
    logic [32:0] par_prod;
    logic [16:0] par;
    logic [17:0] one_plus;
    assign p        = phase[30:15];
    assign par_prod = {1'b0, p} * (33'h10000 - 33'(p));
    assign par      = par_prod[30:14];
    assign one_plus = phase[31] ? 18'(18'h10000 - par) : 18'(18'h10000 + par);

    // ------------------------------------------------------------- datapath

    logic [15:0]        depth_x = '0;
    logic [DELAY_W-1:0] delay_q = '0;
    logic signed [23:0] near    = '0, far = '0;

    // The delay now: 0.5 ms + depth * (1 + lfo), clamped.
    logic [19:0] depth_q12;
    logic [37:0] swing;
    logic [31:0] delay_unclamped;
    assign depth_q12       = 20'(depth_x) * 20'(DEPTH_Q12_PER_UNIT);
    assign swing           = depth_q12 * one_plus;
    assign delay_unclamped = 32'(BASE_Q) + 32'(swing >> 16);

    // Linear interpolation between the newer (near) and older (far) entries.
    // (4096 - f) + f is exactly 4096, so this can't overflow.
    logic [FRAC_BITS-1:0] frac;
    logic signed [37:0]   interp;
    assign frac   = delay_q[FRAC_BITS-1:0];
    assign interp = near * $signed({1'b0, 13'(13'd4096 - {1'b0, frac})}) + far * $signed({1'b0, frac});

    // ------------------------------------------------------------- sequencer

    typedef enum logic [3:0] {
        S_IDLE,
        S_CALC,      // the delay from the LFO and depth
        S_ADDR_NEAR,
        S_ADDR_FAR,
        S_TAKE_NEAR,
        S_TAKE_FAR,
        S_OUT
    } state_t;

    state_t state = S_IDLE;

    always_ff @(posedge clk) begin
        line_we          <= 1'b0;
        sample_out_valid <= 1'b0;

        if (!rst_n) begin
            state      <= S_IDLE;
            phase_acc  <= '0;
            wr_addr    <= '0;
            sample_out <= '0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (sample_in_valid) begin
                        x       <= sample_in;
                        depth_x <= depth;
                        state   <= S_CALC;
                    end
                end

                S_CALC: begin
                    delay_q <= delay_unclamped > 32'(MAX_DELAY_Q) ? DELAY_W'(MAX_DELAY_Q)
                                                                  : delay_unclamped[DELAY_W-1:0];
                    state   <= S_ADDR_NEAR;
                end

                S_ADDR_NEAR: begin
                    rd_addr <= wr_addr - delay_q[DELAY_W-1:FRAC_BITS];
                    state   <= S_ADDR_FAR;
                end

                S_ADDR_FAR: begin
                    rd_addr <= wr_addr - delay_q[DELAY_W-1:FRAC_BITS] - 1'b1;
                    state   <= S_TAKE_NEAR;
                end

                S_TAKE_NEAR: begin
                    near    <= rd_data;
                    line_we <= 1'b1;        // x goes in at wr_addr as S_TAKE_FAR ends
                    state   <= S_TAKE_FAR;
                end

                S_TAKE_FAR: begin
                    far   <= rd_data;
                    state <= S_OUT;
                end

                S_OUT: begin
                    sample_out       <= 24'(interp >>> FRAC_BITS);
                    sample_out_valid <= 1'b1;
                    wr_addr          <= wr_addr + 1'b1;
                    phase_acc        <= phase_acc + phase_inc;
                    state            <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
