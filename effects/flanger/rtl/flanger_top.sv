`timescale 1ns / 1ps
`include "effect_contract.svh"

// flanger_top — contract wrapper for flanger.sv.
//
// No DSP here. It presents the standard interface from
// router/rtl/effect_contract.svh and slices the parameter bus onto the port
// names flanger.sv uses. Slot numbers match effects/flanger/effect.json.
//
//   slot 0  rate    LFO speed. Stored in centi-hertz: 100 = 1.00 Hz.
//   slot 1  depth   How far the sweep travels above manual: 1.0 = 5 ms.
//   slot 2  res     Resonance: feedback around the delay, capped at 0.95.
//   slot 3  manual  Shortest delay, where the sweep starts. Stored in 0.01 ms steps.

module flanger_top (
    input  logic                            clk,
    input  logic                            rst_n,
    input  logic signed [`SAMPLE_WIDTH-1:0] sample_in,
    input  logic                            sample_in_valid,
    input  logic [`PARAM_BUS_WIDTH-1:0]     params,

    output logic signed [`SAMPLE_WIDTH-1:0] sample_out,
    output logic                            sample_out_valid
);

    flanger u_flanger (
        .clk              (clk),
        .rst_n            (rst_n),
        .sample_in        (sample_in),
        .sample_in_valid  (sample_in_valid),
        .rate             (`PARAM(0)),
        .depth            (`PARAM(1)),
        .res              (`PARAM(2)),
        .manual           (`PARAM(3)),

        .sample_out       (sample_out),
        .sample_out_valid (sample_out_valid)
    );

endmodule
