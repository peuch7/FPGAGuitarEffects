`timescale 1ns / 1ps

// mclk_fwd - puts the codec's MCLK on its pin through an ODDR, the standard way to
// forward a clock from a 7-series FPGA. A clock net wired straight to an output
// reaches the pin through general routing, with a delay and duty cycle that change
// with placement; through the ODDR in the pin's own I/O tile, MCLK leaves the FPGA
// the same way in every build, lined up with BCLK, the LRCs and PBDAT, which come
// from the I/O flip-flops next to it (IOB in the XDC).
//
// INVERT = 1 forwards MCLK upside down, so the codec sees BCLK, LRC and data change
// half an MCLK period (40 ns) away from MCLK's rising edge instead of on it.

module mclk_fwd #(
    parameter int INVERT = 0
) (
    input  logic mclk,
    output logic mclk_out
);

`ifdef VERILATOR
    assign mclk_out = (INVERT != 0) ? ~mclk : mclk;
`else
    ODDR #(
        .DDR_CLK_EDGE ("SAME_EDGE"),
        .INIT         (1'b0),
        .SRTYPE       ("SYNC")
    ) u_oddr (
        .Q  (mclk_out),
        .C  (mclk),
        .CE (1'b1),
        .D1 (INVERT == 0),      // first half of each period: high, unless inverted
        .D2 (INVERT != 0),
        .R  (1'b0),
        .S  (1'b0)
    );
`endif

endmodule
