`timescale 1ns / 1ps

// RV32I Program Counter.
// Stores the address of the current instruction.
// The next-PC selection (PC+4, branch/jump target) is external.
// Synchronous active-high reset; enable=0 holds the current PC.
module program_counter #(
    parameter PC_WIDTH = 32,
    parameter RESET_ADDRESS = 32'h00000000
) (
    input  wire                  clk,
    input  wire                  rst,
    input  wire                  enable,
    input  wire [PC_WIDTH-1:0]   next_pc,
    output reg  [PC_WIDTH-1:0]   pc,
    output wire [PC_WIDTH-1:0]   pc_plus4
);

    assign pc_plus4 = pc + {{(PC_WIDTH-3){1'b0}}, 3'b100};

    always @(posedge clk) begin
        if (rst)
            pc <= RESET_ADDRESS;
        else if (enable)
            pc <= next_pc;
    end

endmodule
