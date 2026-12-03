`timescale 1ns / 1ps
`include "effect_contract.svh"
//
// boost.sv
//
// A clean boost: the signal times a fixed gain, 0 to +12 dB in 0.5 dB steps,
// saturated to 24 bits. Use it as a solo boost, or at the end of a preset to
// bring it back to the dry signal's loudness (effects that trade dry for wet
// can't add level on their own). Placed before a drive it pushes the clipper
// harder, as a boost pedal in front of an amp does.
//
// Knob (slot 0): gain, in half-dB steps, 0..24 (effect.json: factor 0.5, dB).
// Values above 24 are held at +12 dB.
//
// The router clamps its own output to -1 dBFS (router_pl.sv), so a boost that
// saturates sounds like clipping, never like the DAC wrapping.
//
// Latency: 1 clock.
//
module boost (
    input  logic                            clk,
    input  logic                            rst_n,
    input  logic signed [`SAMPLE_WIDTH-1:0] sample_in,
    input  logic                            sample_in_valid,
    input  logic [`PARAM_BUS_WIDTH-1:0]     params,

    output logic signed [`SAMPLE_WIDTH-1:0] sample_out,
    output logic                            sample_out_valid
);

    wire [15:0] gain_half_db = `PARAM(0);

    // round(65536 * 10^(k / 40)): k half-dB steps as a linear gain, unsigned Q16.
    logic [18:0] g;
    always_comb begin
        case (gain_half_db > 16'd24 ? 5'd24 : gain_half_db[4:0])
            5'd0:  g = 19'd65536;
            5'd1:  g = 19'd69419;
            5'd2:  g = 19'd73533;
            5'd3:  g = 19'd77890;
            5'd4:  g = 19'd82505;
            5'd5:  g = 19'd87394;
            5'd6:  g = 19'd92572;
            5'd7:  g = 19'd98057;
            5'd8:  g = 19'd103868;
            5'd9:  g = 19'd110022;
            5'd10: g = 19'd116541;
            5'd11: g = 19'd123447;
            5'd12: g = 19'd130762;
            5'd13: g = 19'd138510;
            5'd14: g = 19'd146717;
            5'd15: g = 19'd155410;
            5'd16: g = 19'd164619;
            5'd17: g = 19'd174373;
            5'd18: g = 19'd184706;
            5'd19: g = 19'd195650;
            5'd20: g = 19'd207243;
            5'd21: g = 19'd219523;
            5'd22: g = 19'd232531;
            5'd23: g = 19'd246309;
            default: g = 19'd260904;
        endcase
    end

    // 24 x 20 bits, rounded to nearest, saturated.
    logic signed [43:0] prod;
    logic signed [43:0] r;
    assign prod = sample_in * $signed({1'b0, g});
    assign r    = (prod + 44'sd32768) >>> 16;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sample_out       <= '0;
            sample_out_valid <= 1'b0;
        end else begin
            sample_out_valid <= sample_in_valid;
            if (sample_in_valid)
                sample_out <= r >  44'sd8388607 ? 24'sh7F_FFFF
                            : r < -44'sd8388608 ? 24'sh80_0000 : r[23:0];
        end
    end

endmodule
