`timescale 1ns / 1ps
`include "effect_contract.svh"

// vibrato_top — contract wrapper for vibrato.sv.
//
// No DSP here. It presents the standard interface from
// router/rtl/effect_contract.svh and slices the parameter bus onto the port
// names vibrato.sv uses. Slot numbers match effects/vibrato/effect.json.
//
//   slot 0  rate   LFO speed. Stored in centi-hertz: 100 = 1.00 Hz.
//   slot 1  depth  Swing either side of the centre delay. Stored in 0.01 ms steps.

module vibrato_top (
    input  logic                            clk,
    input  logic                            rst_n,
    input  logic signed [`SAMPLE_WIDTH-1:0] sample_in,
    input  logic                            sample_in_valid,
    input  logic [`PARAM_BUS_WIDTH-1:0]     params,

    output logic signed [`SAMPLE_WIDTH-1:0] sample_out,
    output logic                            sample_out_valid
);

    vibrato u_vibrato (
        .clk              (clk),
        .rst_n            (rst_n),
        .sample_in        (sample_in),
        .sample_in_valid  (sample_in_valid),
        .rate             (`PARAM(0)),
        .depth            (`PARAM(1)),

        .sample_out       (sample_out),
        .sample_out_valid (sample_out_valid)
    );

endmodule
