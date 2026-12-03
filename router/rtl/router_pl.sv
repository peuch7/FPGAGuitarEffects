`timescale 1ns / 1ps
`include "effect_contract.svh"
`include "router_patch.svh"

// router_pl.sv — the router as it goes into the Zynq PL.
//
// Audio in and out on the sample stream, and patch memory port A on the
// pins Vivado's AXI BRAM Controller drives. The X_INTERFACE_INFO attributes
// group those pins into one BRAM_PORTA interface, so in the block design it is
// a single connection from axi_bram_ctrl_0/BRAM_PORTA. Simulators ignore them.
//
// Block design, in short:
//   ZYNQ7 PS  M_AXI_GP0 -> AXI Interconnect -> axi_bram_ctrl_0 (AXI4-Lite or
//   AXI4, 32-bit, single port) -> BRAM_PORTA of this module. Give it a 4K
//   range in the address editor; only the first 1 KB is decoded and the rest
//   aliases it.
//
// The ARM side of the protocol is gen/sw/router_map.h. In simulation,
// sim/tb_router.sv stands in for the ARM and the controller.

module router_pl #(
    parameter int BRAM_ADDR_W = 12    // byte address from the controller: 4 KB range
) (
    input  logic                            clk,
    input  logic                            rst_n,

    input  logic signed [`SAMPLE_WIDTH-1:0] sample_in,
    input  logic                            sample_in_valid,
    output logic signed [`SAMPLE_WIDTH-1:0] sample_out,
    output logic                            sample_out_valid,

    (* X_INTERFACE_PARAMETER = "MASTER_TYPE BRAM_CTRL,MEM_ECC NONE,MEM_WIDTH 32,MEM_SIZE 4096,READ_WRITE_MODE READ_WRITE,READ_LATENCY 1" *)
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 BRAM_PORTA CLK" *)
    input  logic                            bram_clk,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 BRAM_PORTA RST" *)
    input  logic                            bram_rst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 BRAM_PORTA EN" *)
    input  logic                            bram_en,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 BRAM_PORTA WE" *)
    input  logic [3:0]                      bram_we,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 BRAM_PORTA ADDR" *)
    input  logic [BRAM_ADDR_W-1:0]          bram_addr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 BRAM_PORTA DIN" *)
    input  logic [31:0]                     bram_wrdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 BRAM_PORTA DOUT" *)
    output logic [31:0]                     bram_rddata,

    // Also in STATUS; brought out for LEDs or an ILA.
    output logic                            busy,
    output logic                            overrun,
    output logic                            fx_timeout
);

    localparam int AW = `ROUTER_RAM_AW;

    // Output ceiling, -1 dBFS. The SSM2603's DAC wraps (+full scale jumps to
    // -full scale) when a clipped waveform's flat tops come within about 6 % of
    // full scale: its interpolation filter overshoots the edges and overflows.
    // Measured on the board: flat tops at 93 % clean, at 94 % wrapped. Clamping
    // here keeps every chain, the empty one included, out of that range.
    //
    // Written so no tool can read it two ways. A first version,
    //   (x > LIM) ? LIM : (x < -LIM) ? -LIM : x
    // simulated correctly in Verilator and Icarus but came out of Vivado with
    // the negative limit near -0.44 instead of -0.891: every negative peak past
    // it was mangled, the dry path included. So no signed arithmetic at all:
    // flipping the sign bit turns two's complement into offset binary
    // (0 = -1.0, 0x800000 = 0, 0xFFFFFF = +1.0), which orders the same way as
    // plain unsigned numbers, and both limits are compared as unsigned
    // constants. The result is registered: one clock of latency, and i2s_tx
    // latches on sample_out_valid, so the codec frame timing does not change.
    localparam logic [`SAMPLE_WIDTH-1:0] OUT_HI = 24'h72_0000;   // +0.891 (two's complement)
    localparam logic [`SAMPLE_WIDTH-1:0] OUT_LO = 24'h8E_0000;   // -0.891 (two's complement)
    localparam logic [`SAMPLE_WIDTH-1:0] HI_OB  = 24'hF2_0000;   // +0.891 in offset binary
    localparam logic [`SAMPLE_WIDTH-1:0] LO_OB  = 24'h0E_0000;   // -0.891 in offset binary
    logic signed [`SAMPLE_WIDTH-1:0] routed_out;
    logic                            routed_valid;
    logic        [`SAMPLE_WIDTH-1:0] out_ob;
    logic                            above_hi, below_lo;
    assign out_ob   = {~routed_out[`SAMPLE_WIDTH-1], routed_out[`SAMPLE_WIDTH-2:0]};
    assign above_hi = out_ob > HI_OB;
    assign below_lo = out_ob < LO_OB;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sample_out       <= '0;
            sample_out_valid <= 1'b0;
        end else begin
            sample_out_valid <= routed_valid;
            if (routed_valid) begin
                if (above_hi)      sample_out <= OUT_HI;
                else if (below_lo) sample_out <= OUT_LO;
                else               sample_out <= routed_out;
            end
        end
    end

    // The controller resets its own side; the RAM contents must survive it.
    wire unused_bram_rst = bram_rst;

    logic [AW-1:0]                   ram_addr;
    logic                            ram_we;
    logic [31:0]                     ram_wdata;
    logic [31:0]                     ram_rdata;
    logic [`ROUTER_ID_W-1:0]         fx_sel;
    logic [`PARAM_BUS_WIDTH-1:0]     fx_params;
    logic                            fx_params_load;
    logic signed [`SAMPLE_WIDTH-1:0] fx_sample;
    logic                            fx_valid;
    logic signed [`SAMPLE_WIDTH-1:0] fx_result;
    logic                            fx_result_valid;

    routing u_routing (
        .clk              (clk),
        .rst_n            (rst_n),
        .sample_in        (sample_in),
        .sample_in_valid  (sample_in_valid),
        .sample_out       (routed_out),
        .sample_out_valid (routed_valid),
        .ram_addr         (ram_addr),
        .ram_we           (ram_we),
        .ram_wdata        (ram_wdata),
        .ram_rdata        (ram_rdata),
        .fx_sel           (fx_sel),
        .fx_params        (fx_params),
        .fx_params_load   (fx_params_load),
        .fx_sample        (fx_sample),
        .fx_valid         (fx_valid),
        .fx_result        (fx_result),
        .fx_result_valid  (fx_result_valid),
        .busy             (busy),
        .overrun          (overrun),
        .fx_timeout       (fx_timeout)
    );

    patch_ram u_patch_ram (
        .clka  (bram_clk),
        .ena   (bram_en),
        .wea   (bram_we),
        .addra (bram_addr[AW+1:2]),     // byte address -> word address
        .dina  (bram_wrdata),
        .douta (bram_rddata),
        .clkb  (clk),
        .web   (ram_we),
        .addrb (ram_addr),
        .dinb  (ram_wdata),
        .doutb (ram_rdata)
    );

    effect_bank u_effect_bank (
        .clk             (clk),
        .rst_n           (rst_n),
        .fx_sel          (fx_sel),
        .fx_params       (fx_params),
        .fx_params_load  (fx_params_load),
        .fx_sample       (fx_sample),
        .fx_valid        (fx_valid),
        .fx_result       (fx_result),
        .fx_result_valid (fx_result_valid)
    );

endmodule
