`timescale 1ns / 1ps
`include "highpass_alpha_table.svh"

//
// First-order IIR High-Pass Filter
// Adjustable cutoff frequency: 100 - 2000 Hz
// Sample rate: 48000 Hz
//
// Equation:
// y[n] = alpha * (y[n-1] + x[n] - x[n-1])
//
// alpha puts the -3 dB point exactly at cutoff_hz. It comes from a table, one
// entry every 64 Hz (effects/highpass/gen_alpha_table.py), interpolated with
// the cutoff's low bits: no divider, and no shortcut formula, whose cutoff
// lands above the knob near the top of the range.
// Fixed-point coefficient uses unsigned Q16.
//

module highpass (
    input  logic               clk,
    input  logic               rst_n,

    input  logic signed [23:0] sample_in,
    input  logic               sample_in_valid,

    input  logic        [15:0] cutoff_hz,

    output logic signed [23:0] sample_out,
    output logic               sample_out_valid
);

    localparam int AW    = `HIGHPASS_ALPHA_WIDTH;        // 17
    localparam int SB    = `HIGHPASS_ALPHA_STEP_BITS;    // 6: 64 Hz per entry
    localparam int F_TOP = `HIGHPASS_F_TOP_HZ;           // 2000

    // Coefficient ROM
    (* rom_style = "distributed" *)
    logic [AW-1:0] alpha_tab [0:`HIGHPASS_ALPHA_ENTRIES-1];
    initial begin
        `HIGHPASS_ALPHA_INIT
    end

    // Filter state
    logic signed [23:0] x_prev;
    logic signed [23:0] y_prev;

    // Cutoff frequency and coefficient
    logic [15:0]   cutoff_clamped;
    logic [5:0]    idx;
    logic [SB-1:0] frac;
    logic [AW-1:0] a0, a1;
    logic [AW+SB-1:0] astep;
    logic [AW-1:0] alpha_q16;

    // Intermediate calculations
    logic signed [25:0] difference_and_feedback;
    logic signed [43:0] product;
    logic signed [43:0] rounded_result;
    logic signed [23:0] y_next;

    // Clamp cutoff frequency
    always_comb begin
        if (cutoff_hz < 16'd100)
            cutoff_clamped = 16'd100;
        else if (cutoff_hz > 16'(F_TOP))
            cutoff_clamped = 16'(F_TOP);
        else
            cutoff_clamped = cutoff_hz;
    end

    // alpha between the two table entries around the cutoff. alpha falls as
    // the cutoff rises, so a0 >= a1 and the step is subtracted.
    always_comb begin
        idx       = 6'(cutoff_clamped >> SB);
        frac      = cutoff_clamped[SB-1:0];
        a0        = alpha_tab[idx];
        a1        = alpha_tab[idx + 6'd1];
        astep     = (AW+SB)'(a0 - a1) * (AW+SB)'(frac);
        alpha_q16 = a0 - AW'(astep >> SB);
    end

    // High-pass filter calculation
    always_comb begin
        // Extend to 26 bits before arithmetic
        difference_and_feedback =
            $signed({{2{sample_in[23]}}, sample_in}) -
            $signed({{2{x_prev[23]}}, x_prev}) +
            $signed({{2{y_prev[23]}}, y_prev});

        // Multiply by the fixed-point coefficient
        product =
            difference_and_feedback *
            $signed({1'b0, alpha_q16});

        // Divide by 2^16 with symmetric rounding
        if (product < 0)
            rounded_result =
                -(((-product) + 44'sd32768) >>> 16);
        else
            rounded_result =
                ((product + 44'sd32768) >>> 16);

        // Saturate to signed 24-bit output
        if (rounded_result > 44'sd8388607)
            y_next = 24'sh7fffff;
        else if (rounded_result < -44'sd8388608)
            y_next = 24'sh800000;
        else
            y_next = rounded_result[23:0];
    end

    // Update only when a new sample arrives
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            x_prev           <= '0;
            y_prev           <= '0;
            sample_out       <= '0;
            sample_out_valid <= 1'b0;
        end else begin
            sample_out_valid <= sample_in_valid;

            if (sample_in_valid) begin
                x_prev     <= sample_in;
                y_prev     <= y_next;
                sample_out <= y_next;
            end
        end
    end

endmodule
