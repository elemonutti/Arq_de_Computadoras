`timescale 1ns / 1ps

// Execute stage for the five-stage RV32I pipeline.
// Integrates ALU, forwarding control, operand muxes, branch/jump resolution,
// and the existing EX_MEM pipeline register.
//
// Forwarding select encoding (from forwarding_unit):
//   00 = ID/EX register-file operand
//   10 = EX/MEM ALU result
//   01 = MEM/WB write-back result
module ex_stage (
    input  wire        clk,
    input  wire        rst,

    // ID/EX data and control
    input  wire        id_ex_valid,
    input  wire [31:0] id_ex_pc,
    input  wire [31:0] id_ex_pc4,
    input  wire [31:0] id_ex_rs1_value,
    input  wire [31:0] id_ex_rs2_value,
    input  wire [31:0] id_ex_immediate,
    input  wire [4:0]  id_ex_rs1,
    input  wire [4:0]  id_ex_rs2,
    input  wire [4:0]  id_ex_rd,
    input  wire [2:0]  id_ex_funct3,
    input  wire [3:0]  id_ex_alu_op,
    input  wire [1:0]  id_ex_wb_sel,
    input  wire [1:0]  id_ex_branch_type,
    input  wire        id_ex_reg_write,
    input  wire        id_ex_mem_read,
    input  wire        id_ex_mem_write,
    input  wire        id_ex_alu_src,
    input  wire        id_ex_jump,
    input  wire        id_ex_jalr,

    // Older instruction in EX/MEM, for forwarding
    input  wire [4:0]  ex_mem_rd,
    input  wire        ex_mem_reg_write,
    input  wire        ex_mem_mem_read,
    input  wire [31:0] ex_mem_alu_result,

    // Older instruction in MEM/WB, for forwarding
    input  wire [4:0]  mem_wb_rd,
    input  wire        mem_wb_reg_write,
    input  wire [31:0] mem_wb_writeback_data,

    // EX/MEM pipeline-register control
    input  wire        advance,
    input  wire        ex_mem_stall,
    input  wire        ex_mem_flush,

    // Redirect request toward the PC selection logic
    output wire        redirect_valid,
    output wire [31:0] redirect_target,
    output wire        branch_taken,

    // Forwarding observability
    output wire [1:0]  forward_a,
    output wire [1:0]  forward_b,

    // EX/MEM outputs toward MEM
    output wire        ex_mem_valid,
    output wire [31:0] ex_mem_pc4_out,
    output wire [31:0] ex_mem_alu_result_out,
    output wire [31:0] ex_mem_store_data_out,
    output wire [4:0]  ex_mem_rd_out,
    output wire [2:0]  ex_mem_funct3_out,
    output wire [1:0]  ex_mem_wb_sel_out,
    output wire        ex_mem_reg_write_out,
    output wire        ex_mem_mem_read_out,
    output wire        ex_mem_mem_write_out
);

    wire [31:0] forwarded_rs1;
    wire [31:0] forwarded_rs2;
    wire [31:0] alu_operand_b;
    wire [31:0] alu_result;

    wire branch_equal;
    wire branch_not_equal;

    assign forwarded_rs1 =
        (forward_a == 2'b10) ? ex_mem_alu_result :
        (forward_a == 2'b01) ? mem_wb_writeback_data :
                               id_ex_rs1_value;

    assign forwarded_rs2 =
        (forward_b == 2'b10) ? ex_mem_alu_result :
        (forward_b == 2'b01) ? mem_wb_writeback_data :
                               id_ex_rs2_value;

    assign alu_operand_b = id_ex_alu_src ? id_ex_immediate : forwarded_rs2;

    forwarding_unit forwarding_inst (
        .id_ex_rs1(id_ex_rs1),
        .id_ex_rs2(id_ex_rs2),
        .ex_mem_rd(ex_mem_rd),
        .ex_mem_reg_write(ex_mem_reg_write),
        .ex_mem_mem_read(ex_mem_mem_read),
        .mem_wb_rd(mem_wb_rd),
        .mem_wb_reg_write(mem_wb_reg_write),
        .forward_a(forward_a),
        .forward_b(forward_b)
    );

    alu_rv32 alu_inst (
        .A(forwarded_rs1),
        .B(alu_operand_b),
        .ALU_OP(id_ex_alu_op),
        .RES(alu_result)
    );

    assign branch_equal     = (forwarded_rs1 == forwarded_rs2);
    assign branch_not_equal = (forwarded_rs1 != forwarded_rs2);

    // branch_type encoding from control_unit:
    // 00 = no conditional branch, 01 = BEQ, 10 = BNE.
    assign branch_taken =
        id_ex_valid &&
        ((id_ex_branch_type == 2'b01 && branch_equal) ||
         (id_ex_branch_type == 2'b10 && branch_not_equal));

    // JAL target = PC + immediate.
    // JALR target = (rs1 + immediate) with bit 0 cleared.
    // Conditional branch target = PC + immediate.
    assign redirect_valid =
        id_ex_valid && (id_ex_jump || branch_taken);

    assign redirect_target =
        id_ex_jalr ? ((forwarded_rs1 + id_ex_immediate) & 32'hFFFFFFFE) :
                     (id_ex_pc + id_ex_immediate);

    EX_MEM ex_mem_inst (
        .clk(clk),
        .rst(rst),
        .advance(advance),
        .stall(ex_mem_stall),
        .flush(ex_mem_flush),
        .in_valid(id_ex_valid),

        .pc4_in(id_ex_pc4),
        .alu_result_in(alu_result),
        .store_data_in(forwarded_rs2),
        .rd_in(id_ex_rd),
        .funct3_in(id_ex_funct3),
        .wb_sel_in(id_ex_wb_sel),
        .reg_write_in(id_ex_reg_write && id_ex_valid),
        .mem_read_in(id_ex_mem_read && id_ex_valid),
        .mem_write_in(id_ex_mem_write && id_ex_valid),

        .out_valid(ex_mem_valid),
        .pc4_out(ex_mem_pc4_out),
        .alu_result_out(ex_mem_alu_result_out),
        .store_data_out(ex_mem_store_data_out),
        .rd_out(ex_mem_rd_out),
        .funct3_out(ex_mem_funct3_out),
        .wb_sel_out(ex_mem_wb_sel_out),
        .reg_write_out(ex_mem_reg_write_out),
        .mem_read_out(ex_mem_mem_read_out),
        .mem_write_out(ex_mem_mem_write_out)
    );

endmodule
