`timescale 1ns / 1ps

// Instruction Fetch front-end for the five-stage RV32I pipeline.
//
// The instruction memory has a synchronous read. Therefore, the PC and
// PC+4 associated with a request are registered alongside that request.
// On the following clock edge, IF/ID captures the returned instruction
// together with its matching PC and PC+4.
//
// This first integration block supports sequential fetch, external next-PC
// selection, IF/ID stall, and IF/ID flush. Control-hazard redirect timing
// will be verified and completed when the EX/branch logic is integrated.
module if_stage #(
    parameter ADDR_WIDTH = 8,
    parameter INIT_FILE  = ""
) (
    input  wire        clk,
    input  wire        rst,

    input  wire        fetch_enable,
    input  wire        advance,
    input  wire [31:0] next_pc,

    // Runtime Instruction Memory programming interface.
    input  wire        imem_write_enable,
    input  wire [31:0] imem_write_address,
    input  wire [31:0] imem_write_data,

    input  wire        if_id_stall,
    input  wire        if_id_flush,

    output wire [31:0] pc_current,
    output wire [31:0] pc_plus4_current,

    output wire        if_id_valid,
    output wire [31:0] if_id_pc,
    output wire [31:0] if_id_pc4,
    output wire [31:0] if_id_instruction
);

    wire [31:0] imem_instruction;
    wire        imem_valid;

    reg [31:0] request_pc;
    reg [31:0] request_pc4;
    reg        request_valid;

    wire [31:0] pc_sequential;
    wire imem_write_active;
    wire cpu_advance;
    wire cpu_fetch_enable;

    // A programming transaction freezes the fetch front-end. The top-level
    // also uses this signal to freeze every other pipeline stage.
    assign imem_write_active = (imem_write_enable === 1'b1);
    assign cpu_advance = advance && !imem_write_active;
    assign cpu_fetch_enable = fetch_enable && !imem_write_active;

    assign pc_sequential = pc_plus4_current;

    program_counter #(
        .PC_WIDTH(32),
        .RESET_ADDRESS(32'h00000000)
    ) pc_inst (
        .clk(clk),
        .rst(rst),
        .enable(cpu_fetch_enable && cpu_advance),
        .next_pc(next_pc),
        .pc(pc_current),
        .pc_plus4(pc_plus4_current)
    );

    instruction_memory #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .INIT_FILE(INIT_FILE)
    ) imem_inst (
        .clk(clk),
        .enable(cpu_fetch_enable && cpu_advance),
        .address(pc_current),
        .instruction(imem_instruction),
        .valid(imem_valid),
        .write_enable(imem_write_enable),
        .write_address(imem_write_address),
        .write_data(imem_write_data)
    );

    // Tag each synchronous instruction-memory request with its address.
    // These tags must advance under exactly the same enable as the memory.
    always @(posedge clk) begin
        if (rst) begin
            request_pc    <= 32'b0;
            request_pc4   <= 32'b0;
            request_valid <= 1'b0;
        end
        else if (cpu_fetch_enable && cpu_advance) begin
            request_pc    <= pc_current;
            request_pc4   <= pc_plus4_current;
            request_valid <= 1'b1;
        end
        else if (cpu_advance && !if_id_stall) begin
            // P1: no new request was issued on this edge, so the pending
            // synchronous response is consumed here (captured or flushed by
            // IF/ID). Clearing request_valid prevents IF/ID from capturing
            // the same IMEM response a second time on a later edge.
            request_valid <= 1'b0;
        end
    end

    IF_ID if_id_inst (
        .clk(clk),
        .rst(rst),
        .advance(cpu_advance),
        .stall(if_id_stall),
        .flush(if_id_flush),
        .in_valid(imem_valid && request_valid),
        .pc_in(request_pc),
        .pc4_in(request_pc4),
        .instruction_in(imem_instruction),
        .out_valid(if_id_valid),
        .pc_out(if_id_pc),
        .pc4_out(if_id_pc4),
        .instruction_out(if_id_instruction)
    );

endmodule
