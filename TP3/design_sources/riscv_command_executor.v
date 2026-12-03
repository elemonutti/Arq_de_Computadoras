`timescale 1ns / 1ps

// Executes decoded UART commands and bridges them to riscv_pipeline/debug_unit.
// Payload byte order follows uart_command_controller: payload[7:0] is the
// first received payload byte.
module riscv_command_executor #(
    parameter IMEM_ADDR_WIDTH = 8
)(
    input  wire        clk,
    input  wire        rst,

    // Decoded command interface from uart_command_controller.
    input  wire        command_valid,
    input  wire [7:0]  command_code,
    input  wire [7:0]  command_length,
    input  wire [63:0] command_payload,

    // Response interface back to uart_command_controller.
    output reg         response_valid,
    output reg  [7:0]  response_status,
    output reg         response_data_valid,
    output reg  [31:0] response_data,

    // Control/programming interface to riscv_pipeline.
    output wire        run_enable,
    output reg         cpu_reset,
    output reg         program_length_valid,
    output reg  [31:0] program_length_bytes,
    output reg         imem_write_enable,
    output reg  [31:0] imem_write_address,
    output reg  [31:0] imem_write_data,

    // Debug Unit request/response interface.
    output wire        debug_request_valid,
    output reg  [1:0]  debug_request_type,
    output reg  [31:0] debug_request_index,
    input  wire        debug_request_ready,
    input  wire        debug_response_valid,
    input  wire [31:0] debug_response_data,
    input  wire        debug_response_error,

    // Processor status signals from riscv_pipeline.
    input  wire        debug_halted,
    input  wire        debug_pipeline_empty,
    input  wire        debug_program_done,
    input  wire        debug_program_end_pending,
    input  wire        debug_memory_error,
    input  wire        debug_illegal_instruction,
    input  wire        debug_load_use_hazard,
    input  wire        debug_memory_wait,
    input  wire        debug_redirect,

    output wire        busy
);

    // Command IDs (must match uart_command_controller.v).
    localparam CMD_WRITE_INSTRUCTION = 8'h01;
    localparam CMD_SET_PROGRAM_LENGTH = 8'h02;
    localparam CMD_RUN                = 8'h03;
    localparam CMD_STEP               = 8'h04;
    localparam CMD_READ_REGISTER      = 8'h05;
    localparam CMD_READ_LATCH         = 8'h06;
    localparam CMD_READ_MEMORY        = 8'h07;
    localparam CMD_READ_STATUS        = 8'h08;
    localparam CMD_RESET_CPU          = 8'h09;

    // Response status codes. 00=OK; 04=busy; 05=invalid address;
    // 06=debug access error. Packet errors 01..03 are generated upstream.
    localparam STATUS_OK              = 8'h00;
    localparam STATUS_BAD_LENGTH      = 8'h02;
    localparam STATUS_BUSY            = 8'h04;
    localparam STATUS_BAD_ADDRESS     = 8'h05;
    localparam STATUS_DEBUG_ERROR     = 8'h06;

    localparam DEBUG_REGISTER = 2'b00;
    localparam DEBUG_LATCH    = 2'b01;
    localparam DEBUG_MEMORY   = 2'b10;

    localparam ST_IDLE        = 2'd0;
    localparam ST_DEBUG_ISSUE = 2'd1;
    localparam ST_DEBUG_WAIT  = 2'd2;

    reg [1:0] state;
    reg run_active;
    reg step_pulse;

    // The pipeline advances from the real board clock. RUN holds this enable
    // high; STEP raises it for exactly one rising edge. No generated clock.
    assign run_enable = run_active | step_pulse;

    // A debug request is asserted only when the Debug Unit can accept it.
    assign debug_request_valid = (state == ST_DEBUG_ISSUE) && debug_request_ready;
    assign busy = (state != ST_IDLE) || run_active || step_pulse;

    function address_is_valid;
        input [31:0] address;
        reg [31:0] memory_bytes;
        begin
            memory_bytes = (32'h00000001 << (IMEM_ADDR_WIDTH + 2));
            address_is_valid = (address[1:0] == 2'b00) && (address < memory_bytes);
        end
    endfunction

    function length_is_valid;
        input [31:0] length_bytes;
        reg [31:0] memory_bytes;
        begin
            memory_bytes = (32'h00000001 << (IMEM_ADDR_WIDTH + 2));
            length_is_valid = (length_bytes[1:0] == 2'b00) &&
                              (length_bytes <= memory_bytes);
        end
    endfunction

    // READ_STATUS returns a compact status bitfield in response_data:
    // bit0 halted, bit1 pipeline empty, bit2 program done,
    // bit3 end-of-program drain pending, bit4 memory error,
    // bit5 illegal instruction, bit6 load-use hazard, bit7 memory wait,
    // bit8 redirect accepted. The PC remains exposed by riscv_pipeline.debug_pc.
    function [31:0] pack_status;
        input halted;
        input pipeline_empty;
        input program_done;
        input end_pending;
        input memory_error;
        input illegal_instruction;
        input load_use_hazard;
        input memory_wait;
        input redirect;
        begin
            pack_status = {23'b0, redirect, memory_wait, load_use_hazard,
                           illegal_instruction, memory_error, end_pending,
                           program_done, pipeline_empty, halted};
        end
    endfunction

    always @(posedge clk) begin
        if (rst) begin
            state <= ST_IDLE;
            run_active <= 1'b0;
            step_pulse <= 1'b0;

            response_valid <= 1'b0;
            response_status <= STATUS_OK;
            response_data_valid <= 1'b0;
            response_data <= 32'b0;

            cpu_reset <= 1'b0;
            program_length_valid <= 1'b0;
            program_length_bytes <= 32'b0;
            imem_write_enable <= 1'b0;
            imem_write_address <= 32'b0;
            imem_write_data <= 32'b0;

            debug_request_type <= DEBUG_REGISTER;
            debug_request_index <= 32'b0;
        end else begin
            // All command actions are pulses unless explicitly latched.
            response_valid <= 1'b0;
            response_data_valid <= 1'b0;
            cpu_reset <= 1'b0;
            imem_write_enable <= 1'b0;
            step_pulse <= 1'b0;

            // Stop continuous execution only after the processor has drained.
            if (run_active && (debug_halted || debug_program_done))
                run_active <= 1'b0;

            case (state)
                ST_IDLE: begin
                    if (command_valid) begin
                        case (command_code)
                            CMD_WRITE_INSTRUCTION: begin
                                if (command_length != 8'd8) begin
                                    response_status <= STATUS_BAD_LENGTH;
                                    response_valid <= 1'b1;
                                end else if (run_active || step_pulse) begin
                                    response_status <= STATUS_BUSY;
                                    response_valid <= 1'b1;
                                end else if (!address_is_valid(command_payload[31:0])) begin
                                    response_status <= STATUS_BAD_ADDRESS;
                                    response_valid <= 1'b1;
                                end else begin
                                    // Payload bytes 0..3 = byte address;
                                    // payload bytes 4..7 = 32-bit instruction.
                                    imem_write_address <= command_payload[31:0];
                                    imem_write_data <= command_payload[63:32];
                                    imem_write_enable <= 1'b1;
                                    response_status <= STATUS_OK;
                                    response_valid <= 1'b1;
                                end
                            end

                            CMD_SET_PROGRAM_LENGTH: begin
                                if (command_length != 8'd4) begin
                                    response_status <= STATUS_BAD_LENGTH;
                                    response_valid <= 1'b1;
                                end else if (run_active || step_pulse) begin
                                    response_status <= STATUS_BUSY;
                                    response_valid <= 1'b1;
                                end else if (!length_is_valid(command_payload[31:0])) begin
                                    response_status <= STATUS_BAD_ADDRESS;
                                    response_valid <= 1'b1;
                                end else begin
                                    program_length_bytes <= command_payload[31:0];
                                    program_length_valid <= 1'b1;
                                    response_status <= STATUS_OK;
                                    response_valid <= 1'b1;
                                end
                            end

                            CMD_RUN: begin
                                if (command_length != 0) begin
                                    response_status <= STATUS_BAD_LENGTH;
                                end else if (run_active || step_pulse) begin
                                    response_status <= STATUS_BUSY;
                                end else if (debug_halted || debug_program_done) begin
                                    response_status <= STATUS_BUSY;
                                end else begin
                                    run_active <= 1'b1;
                                    response_status <= STATUS_OK;
                                end
                                response_valid <= 1'b1;
                            end

                            CMD_STEP: begin
                                if (command_length != 0) begin
                                    response_status <= STATUS_BAD_LENGTH;
                                end else if (run_active || step_pulse) begin
                                    response_status <= STATUS_BUSY;
                                end else if (debug_halted || debug_program_done) begin
                                    response_status <= STATUS_BUSY;
                                end else begin
                                    step_pulse <= 1'b1;
                                    response_status <= STATUS_OK;
                                end
                                response_valid <= 1'b1;
                            end

                            CMD_READ_REGISTER: begin
                                if (command_length != 8'd1) begin
                                    response_status <= STATUS_BAD_LENGTH;
                                    response_valid <= 1'b1;
                                end else if (command_payload[7:0] > 8'd31) begin
                                    response_status <= STATUS_BAD_ADDRESS;
                                    response_valid <= 1'b1;
                                end else if (run_active || step_pulse) begin
                                    response_status <= STATUS_BUSY;
                                    response_valid <= 1'b1;
                                end else begin
                                    debug_request_type <= DEBUG_REGISTER;
                                    debug_request_index <= {27'b0, command_payload[7:0]};
                                    state <= ST_DEBUG_ISSUE;
                                end
                            end

                            CMD_READ_LATCH: begin
                                if (command_length != 8'd1) begin
                                    response_status <= STATUS_BAD_LENGTH;
                                    response_valid <= 1'b1;
                                end else if (command_payload[7:0] > 8'h7f) begin
                                    response_status <= STATUS_BAD_ADDRESS;
                                    response_valid <= 1'b1;
                                end else if (run_active || step_pulse) begin
                                    response_status <= STATUS_BUSY;
                                    response_valid <= 1'b1;
                                end else begin
                                    debug_request_type <= DEBUG_LATCH;
                                    debug_request_index <= {25'b0, command_payload[7:0]};
                                    state <= ST_DEBUG_ISSUE;
                                end
                            end

                            CMD_READ_MEMORY: begin
                                if (command_length != 8'd4) begin
                                    response_status <= STATUS_BAD_LENGTH;
                                    response_valid <= 1'b1;
                                end else if (run_active || step_pulse) begin
                                    response_status <= STATUS_BUSY;
                                    response_valid <= 1'b1;
                                end else begin
                                    debug_request_type <= DEBUG_MEMORY;
                                    debug_request_index <= command_payload[31:0];
                                    state <= ST_DEBUG_ISSUE;
                                end
                            end

                            CMD_READ_STATUS: begin
                                if (command_length != 0) begin
                                    response_status <= STATUS_BAD_LENGTH;
                                    response_data_valid <= 1'b0;
                                end else begin
                                    response_status <= STATUS_OK;
                                    response_data <= pack_status(
                                        debug_halted, debug_pipeline_empty,
                                        debug_program_done, debug_program_end_pending,
                                        debug_memory_error, debug_illegal_instruction,
                                        debug_load_use_hazard, debug_memory_wait,
                                        debug_redirect
                                    );
                                    response_data_valid <= 1'b1;
                                end
                                response_valid <= 1'b1;
                            end

                            CMD_RESET_CPU: begin
                                if (command_length != 0) begin
                                    response_status <= STATUS_BAD_LENGTH;
                                end else begin
                                    // Pipeline reset clears PC, registers and pipeline
                                    // latches. Instruction Memory and Data Memory have
                                    // no reset input, so both keep their contents (D-90).
                                    cpu_reset <= 1'b1;
                                    run_active <= 1'b0;
                                    step_pulse <= 1'b0;
                                    program_length_valid <= 1'b0;
                                    response_status <= STATUS_OK;
                                end
                                response_valid <= 1'b1;
                            end

                            default: begin
                                // Normally unreachable: controller rejects unknown IDs.
                                response_status <= 8'h01;
                                response_valid <= 1'b1;
                            end
                        endcase
                    end
                end

                ST_DEBUG_ISSUE: begin
                    if (debug_request_ready)
                        state <= ST_DEBUG_WAIT;
                end

                ST_DEBUG_WAIT: begin
                    if (debug_response_valid) begin
                        response_valid <= 1'b1;
                        response_data_valid <= !debug_response_error;
                        response_data <= debug_response_data;
                        response_status <= debug_response_error ?
                                           STATUS_DEBUG_ERROR : STATUS_OK;
                        state <= ST_IDLE;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
