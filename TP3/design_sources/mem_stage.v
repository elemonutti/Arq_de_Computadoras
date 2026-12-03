`timescale 1ns / 1ps

// Memory Access stage for the five-stage RV32I pipeline.
//
// The existing Data Memory has a synchronous read. A load therefore uses
// two MEM-stage phases:
//   1. launch the read and hold EX/MEM (stall_ex_mem = 1);
//   2. on the next cycle, capture read_data into MEM/WB.
//
// Non-load instructions pass through to MEM/WB without waiting.
// Stores are committed by Data Memory on the launch clock edge.
module mem_stage #(
    parameter ADDR_WIDTH = 8
) (
    input  wire        clk,
    input  wire        rst,

    // EX/MEM inputs
    input  wire        ex_mem_valid,
    input  wire [31:0] ex_mem_pc4,
    input  wire [31:0] ex_mem_alu_result,
    input  wire [31:0] ex_mem_store_data,
    input  wire [4:0]  ex_mem_rd,
    input  wire [2:0]  ex_mem_funct3,
    input  wire [1:0]  ex_mem_wb_sel,
    input  wire        ex_mem_reg_write,
    input  wire        ex_mem_mem_read,
    input  wire        ex_mem_mem_write,

    // MEM/WB register control
    input  wire        advance,
    input  wire        mem_wb_stall,
    input  wire        mem_wb_flush,

    // Hold EX/MEM while launching a synchronous load read.
    output wire        stall_ex_mem,

    // MEM/WB outputs toward WB
    output wire        mem_wb_valid,
    output wire [31:0] mem_wb_pc4,
    output wire [31:0] mem_wb_alu_result,
    output wire [31:0] mem_wb_memory_data,
    output wire [4:0]  mem_wb_rd,
    output wire [1:0]  mem_wb_wb_sel,
    output wire        mem_wb_reg_write,

    // Memory diagnostics
    output wire        memory_read_valid,
    output wire        memory_access_error,

    // Debug Unit memory-read interface.
    input  wire        debug_read_enable,
    input  wire [31:0] debug_read_address,
    output wire [31:0] debug_read_data,
    output wire        debug_read_valid,
    output wire        debug_read_error
);

    reg load_pending;

    wire memory_read;
    wire memory_write;
    wire [31:0] memory_read_data;

    wire mem_wb_input_valid;
    wire [31:0] mem_wb_input_data;

    assign stall_ex_mem =
        ex_mem_valid && ex_mem_mem_read && !load_pending;

    // Launch a read only once for the current EX/MEM load.
    assign memory_read =
        ex_mem_valid && ex_mem_mem_read && !load_pending;

    // A store is committed once when it first reaches MEM.
    assign memory_write =
        ex_mem_valid && ex_mem_mem_write && !load_pending;

    always @(posedge clk) begin
        if (rst) begin
            load_pending <= 1'b0;
        end
        else if (advance) begin
            if (memory_read)
                load_pending <= 1'b1;
            else if (load_pending)
                load_pending <= 1'b0;
            else if (!ex_mem_valid || !ex_mem_mem_read)
                load_pending <= 1'b0;
        end
    end

    data_memory #(
        .ADDR_WIDTH(ADDR_WIDTH)
    ) data_mem_inst (
        .clk(clk),
        .clock_enable(advance),
        .mem_read(memory_read),
        .mem_write(memory_write),
        .address(ex_mem_alu_result),
        .write_data(ex_mem_store_data),
        .funct3(ex_mem_funct3),
        .read_data(memory_read_data),
        .read_valid(memory_read_valid),
        .access_error(memory_access_error),
        .debug_read_enable(debug_read_enable),
        .debug_read_address(debug_read_address),
        .debug_read_data(debug_read_data),
        .debug_read_valid(debug_read_valid),
        .debug_read_error(debug_read_error)
    );

    // On a load, wait for the registered memory response.
    // Other instructions can enter MEM/WB immediately.
    assign mem_wb_input_valid =
        ex_mem_valid &&
        (ex_mem_mem_read ? (load_pending && memory_read_valid) : 1'b1);

    assign mem_wb_input_data =
        ex_mem_mem_read ? memory_read_data : 32'b0;

    MEM_WB mem_wb_inst (
        .clk(clk),
        .rst(rst),
        .advance(advance),
        .stall(mem_wb_stall),
        .flush(mem_wb_flush),
        .in_valid(mem_wb_input_valid),

        .pc4_in(ex_mem_pc4),
        .alu_result_in(ex_mem_alu_result),
        .memory_data_in(mem_wb_input_data),
        .rd_in(ex_mem_rd),
        .wb_sel_in(ex_mem_wb_sel),
        .reg_write_in(ex_mem_reg_write && ex_mem_valid),

        .out_valid(mem_wb_valid),
        .pc4_out(mem_wb_pc4),
        .alu_result_out(mem_wb_alu_result),
        .memory_data_out(mem_wb_memory_data),
        .rd_out(mem_wb_rd),
        .wb_sel_out(mem_wb_wb_sel),
        .reg_write_out(mem_wb_reg_write)
    );

endmodule
