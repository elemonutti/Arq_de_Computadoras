`timescale 1ns / 1ps

// Register file for a 32-bit RISC-V processor.
// - 32 registers, each 32 bits wide.
// - Two combinational read ports.
// - One synchronous write port.
// - x0 is hardwired to zero.
// - Same-cycle WB-to-ID bypass on both read ports.
module register_file #(
    parameter DATA_WIDTH = 32,
    parameter ADDR_WIDTH = 5,
    parameter NUM_REGS   = 32
) (
    input  wire                   clk,
    input  wire                   rst,

    input  wire                   we,
    input  wire [ADDR_WIDTH-1:0]  ra1,
    input  wire [ADDR_WIDTH-1:0]  ra2,
    input  wire [ADDR_WIDTH-1:0]  wa,
    input  wire [DATA_WIDTH-1:0]  wd,

    output wire [DATA_WIDTH-1:0]  rd1,
    output wire [DATA_WIDTH-1:0]  rd2,

    // Independent combinational read port for the Debug Unit.
    input  wire [ADDR_WIDTH-1:0]  debug_ra,
    output wire [DATA_WIDTH-1:0]  debug_rd
);

    reg [DATA_WIDTH-1:0] regs [0:NUM_REGS-1];
    integer i;

    // Synchronous reset. x0 is not stored as writable state.
    always @(posedge clk) begin
        if (rst) begin
            for (i = 1; i < NUM_REGS; i = i + 1)
                regs[i] <= {DATA_WIDTH{1'b0}};
        end
        else if (we && (wa != {ADDR_WIDTH{1'b0}})) begin
            regs[wa] <= wd;
        end
    end

    // Combinational read with explicit WB-to-ID bypass.
    // x0 always reads as zero, regardless of any attempted write.
    assign rd1 = (ra1 == {ADDR_WIDTH{1'b0}}) ? {DATA_WIDTH{1'b0}} :
                 ((we && (wa == ra1) && !rst) ? wd : regs[ra1]);

    assign rd2 = (ra2 == {ADDR_WIDTH{1'b0}}) ? {DATA_WIDTH{1'b0}} :
                 ((we && (wa == ra2) && !rst) ? wd : regs[ra2]);

    // Debug reads do not modify architectural state.
    assign debug_rd = (debug_ra == {ADDR_WIDTH{1'b0}}) ?
                      {DATA_WIDTH{1'b0}} : regs[debug_ra];

endmodule
