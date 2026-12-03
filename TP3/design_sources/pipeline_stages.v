`timescale 1ns / 1ps

// Concrete pipeline-stage registers for the RV32I datapath.
// All registers are synchronous and use the generic pipeline_reg module.
// Reset is synchronous, active-high. Flush injects a bubble.
// advance=0 holds all state; stall holds only the selected register.

module IF_ID (
    input wire clk, rst, advance, stall, flush,
    input wire in_valid,
    input wire [31:0] pc_in,
    input wire [31:0] pc4_in,
    input wire [31:0] instruction_in,
    output wire out_valid,
    output wire [31:0] pc_out,
    output wire [31:0] pc4_out,
    output wire [31:0] instruction_out
);
    wire [95:0] packed_out;
    pipeline_reg #(.DATA_WIDTH(96)) reg_if_id (
        .clk(clk), .rst(rst), .advance(advance), .stall(stall),
        .flush(flush), .in_valid(in_valid),
        .data_in({pc_in, pc4_in, instruction_in}),
        .data_out(packed_out), .out_valid(out_valid)
    );
    assign {pc_out, pc4_out, instruction_out} = packed_out;
endmodule


module ID_EX (
    input wire clk, rst, advance, stall, flush,
    input wire in_valid,
    input wire [31:0] pc_in, pc4_in,
    input wire [31:0] rs1_value_in, rs2_value_in, immediate_in,
    input wire [4:0] rs1_in, rs2_in, rd_in,
    input wire [2:0] funct3_in,
    input wire [3:0] alu_op_in,
    input wire [1:0] wb_sel_in, branch_type_in,
    input wire reg_write_in, mem_read_in, mem_write_in, alu_src_in,
    input wire jump_in, jalr_in,

    output wire out_valid,
    output wire [31:0] pc_out, pc4_out,
    output wire [31:0] rs1_value_out, rs2_value_out, immediate_out,
    output wire [4:0] rs1_out, rs2_out, rd_out,
    output wire [2:0] funct3_out,
    output wire [3:0] alu_op_out,
    output wire [1:0] wb_sel_out, branch_type_out,
    output wire reg_write_out, mem_read_out, mem_write_out, alu_src_out,
    output wire jump_out, jalr_out
);
    localparam WIDTH = 32*5 + 5*3 + 3 + 4 + 2*2 + 6;
    wire [WIDTH-1:0] packed_out;

    pipeline_reg #(.DATA_WIDTH(WIDTH)) reg_id_ex (
        .clk(clk), .rst(rst), .advance(advance), .stall(stall),
        .flush(flush), .in_valid(in_valid),
        .data_in({
            pc_in, pc4_in, rs1_value_in, rs2_value_in, immediate_in,
            rs1_in, rs2_in, rd_in, funct3_in, alu_op_in,
            wb_sel_in, branch_type_in,
            reg_write_in, mem_read_in, mem_write_in, alu_src_in,
            jump_in, jalr_in
        }),
        .data_out(packed_out), .out_valid(out_valid)
    );

    assign {
        pc_out, pc4_out, rs1_value_out, rs2_value_out, immediate_out,
        rs1_out, rs2_out, rd_out, funct3_out, alu_op_out,
        wb_sel_out, branch_type_out,
        reg_write_out, mem_read_out, mem_write_out, alu_src_out,
        jump_out, jalr_out
    } = packed_out;
endmodule


module EX_MEM (
    input wire clk, rst, advance, stall, flush,
    input wire in_valid,
    input wire [31:0] pc4_in, alu_result_in, store_data_in,
    input wire [4:0] rd_in,
    input wire [2:0] funct3_in,
    input wire [1:0] wb_sel_in,
    input wire reg_write_in, mem_read_in, mem_write_in,

    output wire out_valid,
    output wire [31:0] pc4_out, alu_result_out, store_data_out,
    output wire [4:0] rd_out,
    output wire [2:0] funct3_out,
    output wire [1:0] wb_sel_out,
    output wire reg_write_out, mem_read_out, mem_write_out
);
    localparam WIDTH = 32*3 + 5 + 3 + 2 + 3;
    wire [WIDTH-1:0] packed_out;

    pipeline_reg #(.DATA_WIDTH(WIDTH)) reg_ex_mem (
        .clk(clk), .rst(rst), .advance(advance), .stall(stall),
        .flush(flush), .in_valid(in_valid),
        .data_in({
            pc4_in, alu_result_in, store_data_in, rd_in, funct3_in,
            wb_sel_in, reg_write_in, mem_read_in, mem_write_in
        }),
        .data_out(packed_out), .out_valid(out_valid)
    );

    assign {
        pc4_out, alu_result_out, store_data_out, rd_out, funct3_out,
        wb_sel_out, reg_write_out, mem_read_out, mem_write_out
    } = packed_out;
endmodule


module MEM_WB (
    input wire clk, rst, advance, stall, flush,
    input wire in_valid,
    input wire [31:0] pc4_in, alu_result_in, memory_data_in,
    input wire [4:0] rd_in,
    input wire [1:0] wb_sel_in,
    input wire reg_write_in,

    output wire out_valid,
    output wire [31:0] pc4_out, alu_result_out, memory_data_out,
    output wire [4:0] rd_out,
    output wire [1:0] wb_sel_out,
    output wire reg_write_out
);
    localparam WIDTH = 32*3 + 5 + 2 + 1;
    wire [WIDTH-1:0] packed_out;

    pipeline_reg #(.DATA_WIDTH(WIDTH)) reg_mem_wb (
        .clk(clk), .rst(rst), .advance(advance), .stall(stall),
        .flush(flush), .in_valid(in_valid),
        .data_in({
            pc4_in, alu_result_in, memory_data_in, rd_in,
            wb_sel_in, reg_write_in
        }),
        .data_out(packed_out), .out_valid(out_valid)
    );

    assign {
        pc4_out, alu_result_out, memory_data_out, rd_out,
        wb_sel_out, reg_write_out
    } = packed_out;
endmodule
