`timescale 1ns / 1ps
`include "effect_contract.svh"

// The echo controls are reserved until the echo core is implemented.
module echo_top (
    input  logic                            clk,
    input  logic                            rst_n,
    input  logic signed [`SAMPLE_WIDTH-1:0] sample_in,
    input  logic                            sample_in_valid,
    input  logic [`PARAM_BUS_WIDTH-1:0]     params,
    output logic signed [`SAMPLE_WIDTH-1:0] sample_out,
    output logic                            sample_out_valid
);
    wire unused_params = ^params;

    echo u_echo (
        .clk(clk),
        .rst_n(rst_n),
        .sample_in(sample_in),
        .sample_in_valid(sample_in_valid),
        .sample_out(sample_out),
        .sample_out_valid(sample_out_valid)
    );
endmodule
