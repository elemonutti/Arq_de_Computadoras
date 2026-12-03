`timescale 1ns / 1ps

// Write Back selection stage for the five-stage RV32I pipeline.
//
// wb_sel encoding used by the existing Control Unit:
//   00 = ALU result
//   01 = Data Memory read result
//   10 = PC + 4 (JAL/JALR return address)
//
// This module is combinational. The actual architectural register write
// is performed by the Register File on the next active clock edge.
module wb_stage (
    input  wire        mem_wb_valid,
    input  wire [31:0] mem_wb_alu_result,
    input  wire [31:0] mem_wb_memory_data,
    input  wire [31:0] mem_wb_pc4,
    input  wire [4:0]  mem_wb_rd,
    input  wire [1:0]  mem_wb_wb_sel,
    input  wire        mem_wb_reg_write,

    output wire        wb_reg_write,
    output wire [4:0]  wb_rd,
    output reg  [31:0] wb_data,
    output wire        wb_valid,
    output wire        wb_illegal_sel
);

    assign wb_valid = mem_wb_valid;

    // Never write x0, even if an upstream control signal is incorrect.
    assign wb_reg_write =
        mem_wb_valid && mem_wb_reg_write && (mem_wb_rd != 5'd0) &&  (mem_wb_wb_sel != 2'b11);

    assign wb_rd = mem_wb_rd;

    assign wb_illegal_sel =
        mem_wb_valid && (mem_wb_wb_sel == 2'b11);

    always @(*) begin
        case (mem_wb_wb_sel)
            2'b00: wb_data = mem_wb_alu_result;
            2'b01: wb_data = mem_wb_memory_data;
            2'b10: wb_data = mem_wb_pc4;
            default: wb_data = 32'b0;
        endcase
    end

endmodule
