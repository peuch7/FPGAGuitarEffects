`timescale 1ns / 1ps
`include "effect_contract.svh"

// phaser_top — contract wrapper for phaser.sv.
//
// No DSP here. It presents the standard interface from
// router/rtl/effect_contract.svh and slices the parameter bus onto the port
// names phaser.sv uses. Slot numbers match effects/phaser/effect.json.
//
//   slot 0  rate    LFO speed. Stored in centi-hertz: 100 = 1.00 Hz.
//   slot 1  depth   How far the sweep travels.
//   slot 2  res     Resonance: feedback around the all-passes, capped at 0.9.
//   slot 3  mix     Dry/wet balance; 0.5 gives the deepest notches.

module phaser_top (
    input  logic                            clk,
    input  logic                            rst_n,
    input  logic signed [`SAMPLE_WIDTH-1:0] sample_in,
    input  logic                            sample_in_valid,
    input  logic [`PARAM_BUS_WIDTH-1:0]     params,

    output logic signed [`SAMPLE_WIDTH-1:0] sample_out,
    output logic                            sample_out_valid
);

    phaser u_phaser (
        .clk              (clk),
        .rst_n            (rst_n),
        .sample_in        (sample_in),
        .sample_in_valid  (sample_in_valid),
        .rate             (`PARAM(0)),
        .depth            (`PARAM(1)),
        .res              (`PARAM(2)),
        .mix              (`PARAM(3)),

        .sample_out       (sample_out),
        .sample_out_valid (sample_out_valid)
    );

endmodule
