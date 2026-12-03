`timescale 1ns / 1ps
`include "lowpass_alpha_table.svh"

//
// First-order IIR Low-Pass Filter
// Adjustable cutoff frequency: 100 - 10000 Hz
// Sample rate: 48000 Hz
//
// Equation:
// y[n] = y[n-1] + alpha * (x[n] - y[n-1])
//
// alpha puts the -3 dB point exactly at cutoff_hz. It comes from a table, one
// entry every 256 Hz (effects/lowpass/gen_alpha_table.py), interpolated with
// the cutoff's low byte: no divider, and no shortcut formula, whose cutoff
// lands well below the knob near the top of the range.
// Fixed-point coefficient uses unsigned Q16.
//

module lowpass (
    input  logic               clk,
    input  logic               rst_n,

    input  logic signed [23:0] sample_in,
    input  logic               sample_in_valid,

    input  logic        [15:0] cutoff_hz,

    output logic signed [23:0] sample_out,
    output logic               sample_out_valid
);

    localparam int AW = `LOWPASS_ALPHA_WIDTH;        // 17
    localparam int SB = `LOWPASS_ALPHA_STEP_BITS;    // 8: 256 Hz per entry

    // Coefficient ROM
    (* rom_style = "distributed" *)
    logic [AW-1:0] alpha_tab [0:`LOWPASS_ALPHA_ENTRIES-1];
    initial begin
        `LOWPASS_ALPHA_INIT
    end

    // Filter state
    logic signed [23:0] y_prev;

    // Cutoff frequency and coefficient
    logic [15:0]   cutoff_clamped;
    logic [5:0]    idx;
    logic [SB-1:0] frac;
    logic [AW-1:0] a0, a1;
    logic [AW+SB-1:0] astep;
    logic [AW-1:0] alpha_q16;

    // Intermediate calculations
    logic signed [24:0] difference;
    logic signed [42:0] product;
    logic signed [42:0] increment;
    logic signed [24:0] y_next;

    // Clamp cutoff frequency
    always_comb begin
        if (cutoff_hz < 100)
            cutoff_clamped = 16'd100;
        else if (cutoff_hz > 10000)
            cutoff_clamped = 16'd10000;
        else
            cutoff_clamped = cutoff_hz;
    end

    // alpha between the two table entries around the cutoff. alpha rises with
    // the cutoff, so a1 >= a0 and the step is unsigned.
    always_comb begin
        idx       = 6'(cutoff_clamped >> SB);
        frac      = cutoff_clamped[SB-1:0];
        a0        = alpha_tab[idx];
        a1        = alpha_tab[idx + 6'd1];
        astep     = (AW+SB)'(a1 - a0) * (AW+SB)'(frac);
        alpha_q16 = a0 + AW'(astep >> SB);
    end

    // Low-pass filter calculation
    always_comb begin
        // Extend to 25 bits before subtraction
        difference =
            $signed({sample_in[23], sample_in}) -
            $signed({y_prev[23], y_prev});

        // Multiply by the fixed-point coefficient
        product =
            difference * $signed({1'b0, alpha_q16});

        // Divide by 2^16, rounding to nearest
        increment = (product + 43'sd32768) >>> 16;

        // Add to previous filtered output. alpha < 1, so this stays between
        // y[n-1] and x[n] and fits in 24 bits.
        y_next =
            $signed({y_prev[23], y_prev}) +
            $signed(increment[24:0]);
    end

    // Update only when a new sample arrives
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            y_prev           <= '0;
            sample_out       <= '0;
            sample_out_valid <= 1'b0;
        end else begin
            sample_out_valid <= sample_in_valid;

            if (sample_in_valid) begin
                y_prev    <= y_next[23:0];
                sample_out <= y_next[23:0];
            end
        end
    end

endmodule
