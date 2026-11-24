`timescale 1ns / 1ps

// Placeholder until the feed-forward echo is implemented.
module echo (
    input  logic               clk,
    input  logic               rst_n,
    input  logic signed [23:0] sample_in,
    input  logic               sample_in_valid,
    output logic signed [23:0] sample_out,
    output logic               sample_out_valid
);
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sample_out <= '0;
            sample_out_valid <= 1'b0;
        end else begin
            if (sample_in_valid)
                sample_out <= sample_in;
            sample_out_valid <= sample_in_valid;
        end
    end
endmodule
