`timescale 1ns / 1ps

// Forwarding control for a five-stage RV32I pipeline.
// Select encoding:
//   00 = Register File operand
//   10 = EX/MEM ALU result
//   01 = MEM/WB write-back value
//
// The newest matching producer has priority. If EX/MEM matches a source,
// it blocks an older MEM/WB match even when EX/MEM is a load. A load's
// data is not available from EX/MEM; the Hazard Detection Unit must ensure
// the dependent instruction does not reach EX until the load can be
// forwarded from MEM/WB.
module forwarding_unit (
    input  wire [4:0] id_ex_rs1,
    input  wire [4:0] id_ex_rs2,

    input  wire [4:0] ex_mem_rd,
    input  wire       ex_mem_reg_write,
    input  wire       ex_mem_mem_read,

    input  wire [4:0] mem_wb_rd,
    input  wire       mem_wb_reg_write,

    output reg  [1:0] forward_a,
    output reg  [1:0] forward_b
);

    wire ex_mem_match_a =
        ex_mem_reg_write && (ex_mem_rd != 5'd0) &&
        (ex_mem_rd == id_ex_rs1);

    wire ex_mem_match_b =
        ex_mem_reg_write && (ex_mem_rd != 5'd0) &&
        (ex_mem_rd == id_ex_rs2);

    wire mem_wb_match_a =
        mem_wb_reg_write && (mem_wb_rd != 5'd0) &&
        (mem_wb_rd == id_ex_rs1);

    wire mem_wb_match_b =
        mem_wb_reg_write && (mem_wb_rd != 5'd0) &&
        (mem_wb_rd == id_ex_rs2);

    always @(*) begin
        forward_a = 2'b00;
        forward_b = 2'b00;

        // EX/MEM is the youngest producer and blocks older MEM/WB data.
        // A load in EX/MEM cannot be forwarded yet, so select the RF
        // default here; the hazard unit must have inserted the required stall.
        if (ex_mem_match_a) begin
            if (!ex_mem_mem_read)
                forward_a = 2'b10;
            else
                forward_a = 2'b00;
        end
        else if (mem_wb_match_a) begin
            forward_a = 2'b01;
        end

        if (ex_mem_match_b) begin
            if (!ex_mem_mem_read)
                forward_b = 2'b10;
            else
                forward_b = 2'b00;
        end
        else if (mem_wb_match_b) begin
            forward_b = 2'b01;
        end
    end

endmodule
