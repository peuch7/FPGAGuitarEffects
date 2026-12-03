`timescale 1ns / 1ps
//
// flanger.sv
//
// A flanger in the spirit of the Boss BF-3's standard mode, for guitar: a very
// short delay (0.1 to 10 ms) swept by a triangle LFO and mixed 50/50 with the
// dry signal, so the comb filter's notches sweep up and down the spectrum. RES
// feeds the delayed signal back into the line for the sharper, ringing "jet"
// sound.
//
//   x --+---------------------------------------------+
//       +--> (+) --> delay line, 512 samples --> tap --+--> (x + wet) * 0.707 --> y
//             ^                                  |
//             +---------- res * wet <------------+
//
// The knobs, as the BF-3 names them (flanger_top slices the bus; units and
// ranges are in effects/flanger/effect.json):
//   rate    LFO speed, 0.01 Hz steps
//   depth   how far the sweep travels above manual, Q0.16 of 5 ms
//   res     resonance: the feedback, Q0.16, capped at 0.95 so it can't run away
//   manual  the shortest delay, where the sweep starts: 0.01 ms steps, 0.10..5.00 ms
//
// Two things keep it smooth, as in chorus.sv: the delay is carried in Q12
// samples and the line is read between two entries with linear interpolation,
// so the sweep never steps; and the LFO's phase accumulator carries enough
// fraction that its rate is exact to a fraction of a ppm.
//
// Timing: 9 clocks per sample, of the 256 the chain shares. Every read is at
// least one sample behind the write, so the line is a simple dual-port RAM.
//
module flanger (
    input  logic                            clk,
    input  logic                            rst_n,
    input  logic signed [23:0]              sample_in,
    input  logic                            sample_in_valid,
    input  logic [15:0]                     rate,      // 0.01 Hz steps
    input  logic [15:0]                     depth,     // Q0.16 of the full sweep: 5 ms
    input  logic [15:0]                     res,       // Q0.16 feedback
    input  logic [15:0]                     manual,    // 0.01 ms steps

    output logic signed [23:0]              sample_out,
    output logic                            sample_out_valid
);

    // ---------------------------------------------------------------- sizing

    // manual (5 ms) + the full sweep (5 ms) is 480 samples; a power of two above
    // that wraps the circular address by truncation.
    localparam int BUF_LEN   = 512;
    localparam int ADDR_W    = $clog2(BUF_LEN);
    localparam int FRAC_BITS = 12;                  // the delay in Q12 samples
    localparam int DELAY_W   = ADDR_W + FRAC_BITS;

    // 0.01 ms is 0.48 samples at 48 kHz: 0.48 * 4096 = 1966.08 in Q12.
    localparam int MANUAL_Q12_PER_UNIT = 1966;
    // The sweep at full depth: 5 ms = 240 samples = 983040 in Q12 = 15 * 65536,
    // so ((depth * triangle) >> 16) * 15 is the sweep in Q12.
    localparam int SWEEP_MULT = 15;

    // At least one sample (the line is read a clock after it's addressed, and
    // this sample is written last), and two short of the end for the far entry.
    localparam int MIN_DELAY_Q = 1 << FRAC_BITS;
    localparam int MAX_DELAY_Q = (BUF_LEN - 2) << FRAC_BITS;

    // The phase step per 0.01 Hz: 2^32 / (100 * 48000) = 894.785, carried with 8
    // more fractional bits (2^40 / 4.8e6 = 229065) so the rounding is 3.4e-7 of
    // the rate. The accumulator is 40 bits; the phase is its top 32.
    localparam int PHASE_INC_PER_CHZ_Q8 = 229065;

    localparam logic [15:0] RES_MAX = 16'd62258;    // round(0.95 * 65535)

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
    logic signed [23:0] wr_data = '0;
    logic               line_we = 1'b0;

    always_ff @(posedge clk) begin
        if (line_we) line_mem[wr_addr] <= wr_data;
        rd_data <= line_mem[rd_addr];
    end

    // ------------------------------------------------------------------- LFO

    logic [39:0] phase_acc = '0;
    logic [31:0] phase;
    logic [39:0] phase_inc;
    assign phase     = phase_acc[39:8];
    assign phase_inc = 40'(rate) * 40'(PHASE_INC_PER_CHZ_Q8);

    // A triangle from the phase, 0..65535: up over the first half, down over the second.
    logic [15:0] tri_v;
    assign tri_v = phase[31] ? {~phase[30:16], 1'b1} : {phase[30:16], 1'b0};

    // ------------------------------------------------------------- datapath

    logic signed [23:0] x        = '0;   // the dry sample being processed
    logic [15:0]        depth_x  = '0;
    logic [15:0]        res_x    = '0;
    logic [15:0]        manual_x = '0;
    logic [DELAY_W-1:0] delay_q  = '0;
    logic signed [23:0] near     = '0, far = '0;
    logic signed [23:0] wet      = '0;

    // The delay now: manual + depth * triangle * 5 ms, clamped.
    logic [31:0] sweep_prod, delay_unclamped;
    assign sweep_prod      = depth_x * tri_v;
    assign delay_unclamped = 32'(manual_x) * 32'(MANUAL_Q12_PER_UNIT)
                           + 32'(sweep_prod[31:16]) * 32'(SWEEP_MULT);

    // Linear interpolation between the newer (near) and older (far) entries.
    // (4096 - f) + f is exactly 4096, so this is a convex combination and can't
    // overflow.
    logic [FRAC_BITS-1:0] frac;
    logic signed [37:0]   interp;
    assign frac   = delay_q[FRAC_BITS-1:0];
    assign interp = near * $signed({1'b0, 13'(13'd4096 - {1'b0, frac})}) + far * $signed({1'b0, frac});

    // What goes back into the line: the input plus res times the wet signal,
    // saturated so strong feedback clips instead of wrapping.
    logic signed [40:0] fb_prod;
    logic signed [25:0] line_in;
    logic signed [23:0] line_sat;
    assign fb_prod  = wet * $signed({1'b0, res_x});
    assign line_in  = 26'(x) + 26'(fb_prod >>> 16);
    assign line_sat = line_in > 26'sd8388607  ? 24'sh7FFFFF
                    : line_in < -26'sd8388608 ? 24'sh800000 : line_in[23:0];

    // The output: dry and wet in equal parts, which is what digs the notches,
    // each at 0.707 (equal power) so that on average it is as loud as the dry
    // signal, as a flanger pedal is voiced; (x + wet) / 2 was 3 dB quieter.
    // Saturated: in phase, the sum can pass full scale.
    localparam logic [15:0] EQ_POWER = 16'd46341;      // round(65536 / sqrt(2))
    logic signed [24:0] dry_wet;
    logic signed [41:0] dw_prod;
    logic signed [41:0] dw_round;
    logic signed [23:0] dry_wet_out;
    assign dry_wet  = 25'(x) + 25'(wet);
    assign dw_prod  = dry_wet * $signed({1'b0, EQ_POWER});
    assign dw_round = (dw_prod + 42'sd32768) >>> 16;
    assign dry_wet_out = dw_round >  42'sd8388607 ? 24'sh7FFFFF
                       : dw_round < -42'sd8388608 ? 24'sh800000 : dw_round[23:0];

    // ------------------------------------------------------------- sequencer

    typedef enum logic [3:0] {
        S_IDLE,
        S_CALC,      // the delay from the triangle and the knobs
        S_ADDR_NEAR,
        S_ADDR_FAR,
        S_TAKE_NEAR,
        S_TAKE_FAR,
        S_INTERP,
        S_MIX,       // write the line, mix dry and wet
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
                        // Freeze the knobs for this sample.
                        x        <= sample_in;
                        depth_x  <= depth;
                        res_x    <= res > RES_MAX ? RES_MAX : res;
                        manual_x <= manual;
                        state    <= S_CALC;
                    end
                end

                S_CALC: begin
                    if (delay_unclamped < 32'(MIN_DELAY_Q))      delay_q <= DELAY_W'(MIN_DELAY_Q);
                    else if (delay_unclamped > 32'(MAX_DELAY_Q)) delay_q <= DELAY_W'(MAX_DELAY_Q);
                    else                                         delay_q <= delay_unclamped[DELAY_W-1:0];
                    state <= S_ADDR_NEAR;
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
                    near  <= rd_data;
                    state <= S_TAKE_FAR;
                end

                S_TAKE_FAR: begin
                    far   <= rd_data;
                    state <= S_INTERP;
                end

                S_INTERP: begin
                    wet   <= 24'(interp >>> FRAC_BITS);
                    state <= S_MIX;
                end

                S_MIX: begin
                    wr_data <= line_sat;
                    line_we <= 1'b1;        // written at wr_addr as S_OUT ends
                    state   <= S_OUT;
                end

                S_OUT: begin
                    sample_out       <= dry_wet_out;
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
