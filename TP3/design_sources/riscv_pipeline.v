`timescale 1ns / 1ps

// Top-level five-stage RV32I pipeline.
// This integration reuses the previously verified stage modules.
module riscv_pipeline #(
    parameter IMEM_ADDR_WIDTH = 8,
    parameter DMEM_ADDR_WIDTH = 8,
    parameter IMEM_INIT_FILE = ""
)(
    input wire clk,
    input wire rst,
    input wire run_enable,

    // Optional runtime program length in bytes. Set valid=1 after loading.
    input wire program_length_valid,
    input wire [31:0] program_length_bytes,

    // Runtime Instruction Memory programming interface.
    input wire imem_write_enable,
    input wire [31:0] imem_write_address,
    input wire [31:0] imem_write_data,

    // Debug Unit request/response interface. Requests are accepted while paused.
    input wire debug_request_valid,
    input wire [1:0] debug_request_type,
    input wire [31:0] debug_request_index,
    output wire debug_request_ready,
    output wire debug_response_valid,
    output wire [31:0] debug_response_data,
    output wire debug_response_error,
    output wire debug_busy,

    output wire [31:0] debug_pc,
    output wire [31:0] debug_if_instruction,
    output wire debug_if_valid,
    output wire debug_id_valid,
    output wire debug_ex_valid,
    output wire debug_mem_valid,
    output wire debug_wb_valid,
    output wire debug_wb_reg_write,
    output wire [4:0] debug_wb_rd,
    output wire [31:0] debug_wb_data,
    output wire debug_load_use_hazard,
    output wire debug_memory_wait,
    output wire debug_redirect,
    output wire debug_memory_error,
    output wire debug_illegal_instruction,
    output wire debug_halted,
    output wire debug_pipeline_empty,
    output wire debug_program_done,
    output wire debug_program_end_pending
);

    // IF/ID
    wire [31:0] pc_current, pc_plus4;
    wire if_id_valid;
    wire [31:0] if_id_pc, if_id_pc4, if_id_instruction;

    // ID/EX
    wire id_ex_valid;
    wire [31:0] id_ex_pc, id_ex_pc4;
    wire [31:0] id_ex_rs1_value, id_ex_rs2_value, id_ex_immediate;
    wire [4:0] id_ex_rs1, id_ex_rs2, id_ex_rd;
    wire [2:0] id_ex_funct3;
    wire [3:0] id_ex_alu_op;
    wire [1:0] id_ex_wb_sel, id_ex_branch_type;
    wire id_ex_reg_write, id_ex_mem_read, id_ex_mem_write;
    wire id_ex_alu_src, id_ex_jump, id_ex_jalr;
    wire decode_valid, decode_illegal;

    // EX/MEM
    wire ex_mem_valid;
    wire [31:0] ex_mem_pc4, ex_mem_alu_result, ex_mem_store_data;
    wire [4:0] ex_mem_rd;
    wire [2:0] ex_mem_funct3;
    wire [1:0] ex_mem_wb_sel;
    wire ex_mem_reg_write, ex_mem_mem_read, ex_mem_mem_write;

    // MEM/WB
    wire mem_wb_valid;
    wire [31:0] mem_wb_pc4, mem_wb_alu_result, mem_wb_memory_data;
    wire [4:0] mem_wb_rd;
    wire [1:0] mem_wb_wb_sel;
    wire mem_wb_reg_write;

    // WB
    wire wb_reg_write;
    wire [4:0] wb_rd;
    wire [31:0] wb_data;
    wire wb_valid, wb_illegal_sel;

    // Control and hazard signals
    wire pc_stall, hazard_if_id_stall, hazard_id_ex_flush;
    wire load_use_hazard;
    wire memory_wait, memory_read_valid, memory_access_error;
    wire redirect_valid, redirect_accept, redirect_pending;
    wire [31:0] redirect_target;
    wire branch_taken;
    wire [1:0] forward_a, forward_b;

    wire fetch_enable;
    wire if_id_stall, if_id_flush;
    wire id_ex_stall, id_ex_flush;
    wire ex_mem_stall, ex_mem_flush;
    wire mem_wb_stall, mem_wb_flush;
    wire [31:0] next_pc;
    wire halt_detect;
    wire pipeline_empty;
    wire halted;
    wire program_end_detect;
    wire program_done;
    wire program_end_pending;

    wire imem_write_active;
    wire pipeline_advance;
    wire memory_wait_raw;

    // Debug Unit internal interfaces.
    wire [4:0] debug_register_address;
    wire [31:0] debug_register_data;
    wire [1:0] debug_latch_bank;
    wire [4:0] debug_latch_field;
    reg [31:0] debug_latch_data;
    reg debug_latch_field_valid;
    wire debug_memory_read_enable;
    wire [31:0] debug_memory_read_address;
    wire [31:0] debug_memory_read_data;
    wire debug_memory_read_valid;
    wire debug_memory_read_error;
    wire debug_access_allowed;

    // Treat an omitted/unconnected programming enable as inactive so legacy
    // testbenches using named port connections remain compatible.
    assign imem_write_active = (imem_write_enable === 1'b1);
    assign pipeline_advance = run_enable && !imem_write_active;

    assign halt_detect = if_id_valid && (if_id_instruction == 32'h0000000B);
    // PC points to the next byte address to fetch. A length of N bytes
    // means valid instruction addresses are 0,4,...,N-4.
    // Case equality makes this optional interface safe for legacy testbenches
    // that omit the new named ports (unconnected input resolves to Z).
    assign program_end_detect =
        (program_length_valid === 1'b1) &&
        (program_length_bytes[1:0] == 2'b00) &&
        (pc_current >= program_length_bytes) &&
        !halted && !program_done;
    assign pipeline_empty = !if_id_valid && !id_ex_valid &&
                            !ex_mem_valid && !mem_wb_valid && !wb_valid;

    assign debug_halted = halted;
    assign debug_pipeline_empty = pipeline_empty;
    assign debug_program_done = program_done;
    assign debug_program_end_pending = program_end_pending;

    assign memory_wait = memory_wait_raw;
    assign next_pc = redirect_accept ? redirect_target : pc_plus4;

    assign debug_pc = pc_current;
    assign debug_if_instruction = if_id_instruction;
    assign debug_if_valid = if_id_valid;
    assign debug_id_valid = id_ex_valid;
    assign debug_ex_valid = ex_mem_valid;
    assign debug_mem_valid = mem_wb_valid;
    assign debug_wb_valid = wb_valid;
    assign debug_wb_reg_write = wb_reg_write;
    assign debug_wb_rd = wb_rd;
    assign debug_wb_data = wb_data;
    assign debug_load_use_hazard = load_use_hazard;
    assign debug_memory_wait = memory_wait;
    assign debug_redirect = redirect_accept;
    assign debug_memory_error = memory_access_error;
    assign debug_illegal_instruction = decode_illegal || wb_illegal_sel;

    if_stage #(
        .ADDR_WIDTH(IMEM_ADDR_WIDTH),
        .INIT_FILE(IMEM_INIT_FILE)
    ) if_inst (
        .clk(clk), .rst(rst),
        .fetch_enable(fetch_enable),
        .advance(pipeline_advance),
        .next_pc(next_pc),
        .imem_write_enable(imem_write_enable),
        .imem_write_address(imem_write_address),
        .imem_write_data(imem_write_data),
        .if_id_stall(if_id_stall),
        .if_id_flush(if_id_flush),
        .pc_current(pc_current),
        .pc_plus4_current(pc_plus4),
        .if_id_valid(if_id_valid),
        .if_id_pc(if_id_pc),
        .if_id_pc4(if_id_pc4),
        .if_id_instruction(if_id_instruction)
    );

    hazard_detection_unit hazard_inst (
        .if_id_valid(if_id_valid),
        .if_id_instruction(if_id_instruction),
        .id_ex_valid(id_ex_valid),
        .id_ex_mem_read(id_ex_mem_read),
        .id_ex_rd(id_ex_rd),
        .pc_stall(pc_stall),
        .if_id_stall(hazard_if_id_stall),
        .id_ex_flush(hazard_id_ex_flush)
    );

    id_stage id_inst (
        .clk(clk), .rst(rst),
        .if_id_valid(if_id_valid),
        .if_id_pc(if_id_pc),
        .if_id_pc4(if_id_pc4),
        .if_id_instruction(if_id_instruction),
        .advance(pipeline_advance),
        .id_ex_stall(id_ex_stall),
        .id_ex_flush(id_ex_flush),
        .wb_reg_write(wb_reg_write),
        .wb_rd(wb_rd),
        .wb_data(wb_data),
        .debug_reg_addr(debug_register_address),
        .debug_reg_data(debug_register_data),
        .id_ex_valid(id_ex_valid),
        .id_ex_pc(id_ex_pc),
        .id_ex_pc4(id_ex_pc4),
        .id_ex_rs1_value(id_ex_rs1_value),
        .id_ex_rs2_value(id_ex_rs2_value),
        .id_ex_immediate(id_ex_immediate),
        .id_ex_rs1(id_ex_rs1),
        .id_ex_rs2(id_ex_rs2),
        .id_ex_rd(id_ex_rd),
        .id_ex_funct3(id_ex_funct3),
        .id_ex_alu_op(id_ex_alu_op),
        .id_ex_wb_sel(id_ex_wb_sel),
        .id_ex_branch_type(id_ex_branch_type),
        .id_ex_reg_write(id_ex_reg_write),
        .id_ex_mem_read(id_ex_mem_read),
        .id_ex_mem_write(id_ex_mem_write),
        .id_ex_alu_src(id_ex_alu_src),
        .id_ex_jump(id_ex_jump),
        .id_ex_jalr(id_ex_jalr),
        .decode_valid(decode_valid),
        .decode_illegal(decode_illegal)
    );

    ex_stage ex_inst (
        .clk(clk), .rst(rst),
        .id_ex_valid(id_ex_valid),
        .id_ex_pc(id_ex_pc),
        .id_ex_pc4(id_ex_pc4),
        .id_ex_rs1_value(id_ex_rs1_value),
        .id_ex_rs2_value(id_ex_rs2_value),
        .id_ex_immediate(id_ex_immediate),
        .id_ex_rs1(id_ex_rs1),
        .id_ex_rs2(id_ex_rs2),
        .id_ex_rd(id_ex_rd),
        .id_ex_funct3(id_ex_funct3),
        .id_ex_alu_op(id_ex_alu_op),
        .id_ex_wb_sel(id_ex_wb_sel),
        .id_ex_branch_type(id_ex_branch_type),
        .id_ex_reg_write(id_ex_reg_write),
        .id_ex_mem_read(id_ex_mem_read),
        .id_ex_mem_write(id_ex_mem_write),
        .id_ex_alu_src(id_ex_alu_src),
        .id_ex_jump(id_ex_jump),
        .id_ex_jalr(id_ex_jalr),
        .ex_mem_rd(ex_mem_rd),
        .ex_mem_reg_write(ex_mem_reg_write),
        .ex_mem_mem_read(ex_mem_mem_read),
        .ex_mem_alu_result(ex_mem_alu_result),
        .mem_wb_rd(mem_wb_rd),
        .mem_wb_reg_write(mem_wb_reg_write),
        .mem_wb_writeback_data(wb_data),
        .advance(pipeline_advance),
        .ex_mem_stall(ex_mem_stall),
        .ex_mem_flush(ex_mem_flush),
        .redirect_valid(redirect_valid),
        .redirect_target(redirect_target),
        .branch_taken(branch_taken),
        .forward_a(forward_a),
        .forward_b(forward_b),
        .ex_mem_valid(ex_mem_valid),
        .ex_mem_pc4_out(ex_mem_pc4),
        .ex_mem_alu_result_out(ex_mem_alu_result),
        .ex_mem_store_data_out(ex_mem_store_data),
        .ex_mem_rd_out(ex_mem_rd),
        .ex_mem_funct3_out(ex_mem_funct3),
        .ex_mem_wb_sel_out(ex_mem_wb_sel),
        .ex_mem_reg_write_out(ex_mem_reg_write),
        .ex_mem_mem_read_out(ex_mem_mem_read),
        .ex_mem_mem_write_out(ex_mem_mem_write)
    );

    mem_stage #(.ADDR_WIDTH(DMEM_ADDR_WIDTH)) mem_inst (
        .clk(clk), .rst(rst),
        .ex_mem_valid(ex_mem_valid),
        .ex_mem_pc4(ex_mem_pc4),
        .ex_mem_alu_result(ex_mem_alu_result),
        .ex_mem_store_data(ex_mem_store_data),
        .ex_mem_rd(ex_mem_rd),
        .ex_mem_funct3(ex_mem_funct3),
        .ex_mem_wb_sel(ex_mem_wb_sel),
        .ex_mem_reg_write(ex_mem_reg_write),
        .ex_mem_mem_read(ex_mem_mem_read),
        .ex_mem_mem_write(ex_mem_mem_write),
        .advance(pipeline_advance),
        .mem_wb_stall(mem_wb_stall),
        .mem_wb_flush(mem_wb_flush),
        .stall_ex_mem(memory_wait_raw),
        .mem_wb_valid(mem_wb_valid),
        .mem_wb_pc4(mem_wb_pc4),
        .mem_wb_alu_result(mem_wb_alu_result),
        .mem_wb_memory_data(mem_wb_memory_data),
        .mem_wb_rd(mem_wb_rd),
        .mem_wb_wb_sel(mem_wb_wb_sel),
        .mem_wb_reg_write(mem_wb_reg_write),
        .memory_read_valid(memory_read_valid),
        .memory_access_error(memory_access_error),
        .debug_read_enable(debug_memory_read_enable),
        .debug_read_address(debug_memory_read_address),
        .debug_read_data(debug_memory_read_data),
        .debug_read_valid(debug_memory_read_valid),
        .debug_read_error(debug_memory_read_error)
    );

    wb_stage wb_inst (
        .mem_wb_valid(mem_wb_valid),
        .mem_wb_alu_result(mem_wb_alu_result),
        .mem_wb_memory_data(mem_wb_memory_data),
        .mem_wb_pc4(mem_wb_pc4),
        .mem_wb_rd(mem_wb_rd),
        .mem_wb_wb_sel(mem_wb_wb_sel),
        .mem_wb_reg_write(mem_wb_reg_write),
        .wb_reg_write(wb_reg_write),
        .wb_rd(wb_rd),
        .wb_data(wb_data),
        .wb_valid(wb_valid),
        .wb_illegal_sel(wb_illegal_sel)
    );

    pipeline_control control_inst (
        .clk(clk), .rst(rst),
        .advance_enable(pipeline_advance),
        .load_use_hazard(load_use_hazard),
        .memory_wait(memory_wait),
        .redirect_valid(redirect_valid),
        .halt_detect(halt_detect),
        .program_end_detect(program_end_detect),
        .pipeline_empty(pipeline_empty),
        .halted(halted),
        .program_done(program_done),
        .program_end_pending(program_end_pending),
        .fetch_enable(fetch_enable),
        .if_id_stall(if_id_stall),
        .if_id_flush(if_id_flush),
        .id_ex_stall(id_ex_stall),
        .id_ex_flush(id_ex_flush),
        .ex_mem_stall(ex_mem_stall),
        .ex_mem_flush(ex_mem_flush),
        .mem_wb_stall(mem_wb_stall),
        .mem_wb_flush(mem_wb_flush),
        .redirect_accept(redirect_accept),
        .redirect_pending(redirect_pending)
    );

    // Debug reads are permitted only while the processor is paused and
    // no runtime instruction-memory write is taking place.
    assign debug_access_allowed = !run_enable && !imem_write_active;

    // Select one 32-bit field from the four pipeline latches.
    // request_index[6:5] selects the latch bank; [4:0] selects its field.
    always @(*) begin
        debug_latch_data = 32'b0;
        debug_latch_field_valid = 1'b1;

        case (debug_latch_bank)
            2'b00: begin // IF/ID: 0 valid, 1 PC, 2 PC+4, 3 instruction
                case (debug_latch_field)
                    5'd0: debug_latch_data = {31'b0, if_id_valid};
                    5'd1: debug_latch_data = if_id_pc;
                    5'd2: debug_latch_data = if_id_pc4;
                    5'd3: debug_latch_data = if_id_instruction;
                    default: debug_latch_field_valid = 1'b0;
                endcase
            end
            2'b01: begin // ID/EX
                case (debug_latch_field)
                    5'd0: debug_latch_data = {31'b0, id_ex_valid};
                    5'd1: debug_latch_data = id_ex_pc;
                    5'd2: debug_latch_data = id_ex_pc4;
                    5'd3: debug_latch_data = id_ex_rs1_value;
                    5'd4: debug_latch_data = id_ex_rs2_value;
                    5'd5: debug_latch_data = id_ex_immediate;
                    5'd6: debug_latch_data = {27'b0, id_ex_rs1};
                    5'd7: debug_latch_data = {27'b0, id_ex_rs2};
                    5'd8: debug_latch_data = {27'b0, id_ex_rd};
                    5'd9: debug_latch_data = {29'b0, id_ex_funct3};
                    5'd10: debug_latch_data = {28'b0, id_ex_alu_op};
                    5'd11: debug_latch_data = {30'b0, id_ex_wb_sel};
                    5'd12: debug_latch_data = {30'b0, id_ex_branch_type};
                    5'd13: debug_latch_data = {31'b0, id_ex_reg_write};
                    5'd14: debug_latch_data = {31'b0, id_ex_mem_read};
                    5'd15: debug_latch_data = {31'b0, id_ex_mem_write};
                    5'd16: debug_latch_data = {31'b0, id_ex_alu_src};
                    5'd17: debug_latch_data = {31'b0, id_ex_jump};
                    5'd18: debug_latch_data = {31'b0, id_ex_jalr};
                    default: debug_latch_field_valid = 1'b0;
                endcase
            end
            2'b10: begin // EX/MEM
                case (debug_latch_field)
                    5'd0: debug_latch_data = {31'b0, ex_mem_valid};
                    5'd1: debug_latch_data = ex_mem_pc4;
                    5'd2: debug_latch_data = ex_mem_alu_result;
                    5'd3: debug_latch_data = ex_mem_store_data;
                    5'd4: debug_latch_data = {27'b0, ex_mem_rd};
                    5'd5: debug_latch_data = {29'b0, ex_mem_funct3};
                    5'd6: debug_latch_data = {30'b0, ex_mem_wb_sel};
                    5'd7: debug_latch_data = {31'b0, ex_mem_reg_write};
                    5'd8: debug_latch_data = {31'b0, ex_mem_mem_read};
                    5'd9: debug_latch_data = {31'b0, ex_mem_mem_write};
                    default: debug_latch_field_valid = 1'b0;
                endcase
            end
            2'b11: begin // MEM/WB
                case (debug_latch_field)
                    5'd0: debug_latch_data = {31'b0, mem_wb_valid};
                    5'd1: debug_latch_data = mem_wb_pc4;
                    5'd2: debug_latch_data = mem_wb_alu_result;
                    5'd3: debug_latch_data = mem_wb_memory_data;
                    5'd4: debug_latch_data = {27'b0, mem_wb_rd};
                    5'd5: debug_latch_data = {30'b0, mem_wb_wb_sel};
                    5'd6: debug_latch_data = {31'b0, mem_wb_reg_write};
                    default: debug_latch_field_valid = 1'b0;
                endcase
            end
            default: begin
                debug_latch_field_valid = 1'b0;
            end
        endcase
    end

    debug_unit debug_unit_inst (
        .clk(clk),
        .rst(rst),
        .access_allowed(debug_access_allowed),
        .request_valid(debug_request_valid),
        .request_type(debug_request_type),
        .request_index(debug_request_index),
        .request_ready(debug_request_ready),
        .register_address(debug_register_address),
        .register_data(debug_register_data),
        .latch_bank(debug_latch_bank),
        .latch_field(debug_latch_field),
        .latch_data(debug_latch_data),
        .latch_field_valid(debug_latch_field_valid),
        .memory_read_enable(debug_memory_read_enable),
        .memory_read_address(debug_memory_read_address),
        .memory_read_data(debug_memory_read_data),
        .memory_read_valid(debug_memory_read_valid),
        .memory_read_error(debug_memory_read_error),
        .response_valid(debug_response_valid),
        .response_data(debug_response_data),
        .response_error(debug_response_error),
        .busy(debug_busy)
    );

    assign load_use_hazard = pc_stall && hazard_if_id_stall && hazard_id_ex_flush;

endmodule
