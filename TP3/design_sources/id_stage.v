`timescale 1ns / 1ps

// Instruction Decode stage for the five-stage RV32I pipeline.
// Integrates Control Unit, Register File, Immediate Generator and ID/EX.
// The Register File write port is driven by the future WB stage.
module id_stage (
    input  wire        clk,
    input  wire        rst,

    // IF/ID outputs
    input  wire        if_id_valid,
    input  wire [31:0] if_id_pc,
    input  wire [31:0] if_id_pc4,
    input  wire [31:0] if_id_instruction,

    // Pipeline control for ID/EX
    input  wire        advance,
    input  wire        id_ex_stall,
    input  wire        id_ex_flush,

    // Write-back interface to Register File
    input  wire        wb_reg_write,
    input  wire [4:0]  wb_rd,
    input  wire [31:0] wb_data,

    // Debug Unit read-only register access.
    input  wire [4:0]  debug_reg_addr,
    output wire [31:0] debug_reg_data,

    // ID/EX outputs toward EX
    output wire        id_ex_valid,
    output wire [31:0] id_ex_pc,
    output wire [31:0] id_ex_pc4,
    output wire [31:0] id_ex_rs1_value,
    output wire [31:0] id_ex_rs2_value,
    output wire [31:0] id_ex_immediate,
    output wire [4:0]  id_ex_rs1,
    output wire [4:0]  id_ex_rs2,
    output wire [4:0]  id_ex_rd,
    output wire [2:0]  id_ex_funct3,
    output wire [3:0]  id_ex_alu_op,
    output wire [1:0]  id_ex_wb_sel,
    output wire [1:0]  id_ex_branch_type,
    output wire        id_ex_reg_write,
    output wire        id_ex_mem_read,
    output wire        id_ex_mem_write,
    output wire        id_ex_alu_src,
    output wire        id_ex_jump,
    output wire        id_ex_jalr,

    // Decode status for debug/test
    output wire        decode_valid,
    output wire        decode_illegal
);

    wire reg_write;
    wire mem_read;
    wire mem_write;
    wire alu_src;
    wire [3:0] alu_op;
    wire [1:0] wb_sel;
    wire [1:0] branch_type;
    wire jump;
    wire jalr;
    wire [2:0] mem_funct3;
    wire control_valid;
    wire control_illegal;

    wire [4:0] rs1_addr;
    wire [4:0] rs2_addr;
    wire [4:0] rd_addr;
    wire [31:0] rs1_value;
    wire [31:0] rs2_value;
    wire [31:0] immediate;

    assign rs1_addr = if_id_instruction[19:15];
    assign rs2_addr = if_id_instruction[24:20];
    assign rd_addr  = if_id_instruction[11:7];

    control_unit control_inst (
        .instruction(if_id_instruction),
        .reg_write(reg_write),
        .mem_read(mem_read),
        .mem_write(mem_write),
        .alu_src(alu_src),
        .alu_op(alu_op),
        .wb_sel(wb_sel),
        .branch_type(branch_type),
        .jump(jump),
        .jalr(jalr),
        .mem_funct3(mem_funct3),
        .valid(control_valid),
        .illegal(control_illegal)
    );

    register_file register_file_inst (
        .clk(clk),
        .rst(rst),
        .we(wb_reg_write && advance),
        .ra1(rs1_addr),
        .ra2(rs2_addr),
        .wa(wb_rd),
        .wd(wb_data),
        .rd1(rs1_value),
        .rd2(rs2_value),
        .debug_ra(debug_reg_addr),
        .debug_rd(debug_reg_data)
    );

    immediate_generator immediate_inst (
        .instruction(if_id_instruction),
        .immediate(immediate)
    );

    // HALT is a recognized control instruction, but it does not enter ID/EX.
    // The top-level controller detects it directly from IF/ID.
    wire is_halt;
    assign is_halt = (if_id_instruction == 32'h0000000B);

    // Invalid IF/ID entries, HALT and unsupported instructions become bubbles.
    assign decode_valid   = if_id_valid && control_valid && !is_halt;
    assign decode_illegal = if_id_valid && control_illegal;

    ID_EX id_ex_inst (
        .clk(clk),
        .rst(rst),
        .advance(advance),
        .stall(id_ex_stall),
        .flush(id_ex_flush),
        .in_valid(decode_valid),

        .pc_in(if_id_pc),
        .pc4_in(if_id_pc4),
        .rs1_value_in(rs1_value),
        .rs2_value_in(rs2_value),
        .immediate_in(immediate),
        .rs1_in(rs1_addr),
        .rs2_in(rs2_addr),
        .rd_in(rd_addr),
        .funct3_in(if_id_instruction[14:12]),
        .alu_op_in(alu_op),
        .wb_sel_in(wb_sel),
        .branch_type_in(branch_type),
        .reg_write_in(reg_write && decode_valid),
        .mem_read_in(mem_read && decode_valid),
        .mem_write_in(mem_write && decode_valid),
        .alu_src_in(alu_src),
        .jump_in(jump && decode_valid),
        .jalr_in(jalr && decode_valid),

        .out_valid(id_ex_valid),
        .pc_out(id_ex_pc),
        .pc4_out(id_ex_pc4),
        .rs1_value_out(id_ex_rs1_value),
        .rs2_value_out(id_ex_rs2_value),
        .immediate_out(id_ex_immediate),
        .rs1_out(id_ex_rs1),
        .rs2_out(id_ex_rs2),
        .rd_out(id_ex_rd),
        .funct3_out(id_ex_funct3),
        .alu_op_out(id_ex_alu_op),
        .wb_sel_out(id_ex_wb_sel),
        .branch_type_out(id_ex_branch_type),
        .reg_write_out(id_ex_reg_write),
        .mem_read_out(id_ex_mem_read),
        .mem_write_out(id_ex_mem_write),
        .alu_src_out(id_ex_alu_src),
        .jump_out(id_ex_jump),
        .jalr_out(id_ex_jalr)
    );

endmodule
