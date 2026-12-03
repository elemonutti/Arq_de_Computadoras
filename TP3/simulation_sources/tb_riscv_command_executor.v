`timescale 1ns / 1ps

module tb_riscv_command_executor;
    reg clk = 0;
    reg rst = 1;
    reg command_valid = 0;
    reg [7:0] command_code = 0;
    reg [7:0] command_length = 0;
    reg [63:0] command_payload = 0;

    wire response_valid;
    wire [7:0] response_status;
    wire response_data_valid;
    wire [31:0] response_data;

    wire run_enable;
    wire cpu_reset;
    wire program_length_valid;
    wire [31:0] program_length_bytes;
    wire imem_write_enable;
    wire [31:0] imem_write_address;
    wire [31:0] imem_write_data;

    wire debug_request_valid;
    wire [1:0] debug_request_type;
    wire [31:0] debug_request_index;
    reg debug_request_ready = 1;
    reg debug_response_valid = 0;
    reg [31:0] debug_response_data = 0;
    reg debug_response_error = 0;

    reg debug_halted = 0;
    reg debug_pipeline_empty = 1;
    reg debug_program_done = 0;
    reg debug_program_end_pending = 0;
    reg debug_memory_error = 0;
    reg debug_illegal_instruction = 0;
    reg debug_load_use_hazard = 0;
    reg debug_memory_wait = 0;
    reg debug_redirect = 0;
    wire busy;

    integer tests = 0;
    integer errors = 0;

    riscv_command_executor #(.IMEM_ADDR_WIDTH(8)) dut (
        .clk(clk), .rst(rst),
        .command_valid(command_valid), .command_code(command_code),
        .command_length(command_length), .command_payload(command_payload),
        .response_valid(response_valid), .response_status(response_status),
        .response_data_valid(response_data_valid), .response_data(response_data),
        .run_enable(run_enable), .cpu_reset(cpu_reset),
        .program_length_valid(program_length_valid),
        .program_length_bytes(program_length_bytes),
        .imem_write_enable(imem_write_enable),
        .imem_write_address(imem_write_address), .imem_write_data(imem_write_data),
        .debug_request_valid(debug_request_valid),
        .debug_request_type(debug_request_type),
        .debug_request_index(debug_request_index),
        .debug_request_ready(debug_request_ready),
        .debug_response_valid(debug_response_valid),
        .debug_response_data(debug_response_data),
        .debug_response_error(debug_response_error),
        .debug_halted(debug_halted), .debug_pipeline_empty(debug_pipeline_empty),
        .debug_program_done(debug_program_done),
        .debug_program_end_pending(debug_program_end_pending),
        .debug_memory_error(debug_memory_error),
        .debug_illegal_instruction(debug_illegal_instruction),
        .debug_load_use_hazard(debug_load_use_hazard),
        .debug_memory_wait(debug_memory_wait), .debug_redirect(debug_redirect),
        .busy(busy)
    );

    always #5 clk = ~clk;

    task send_command;
        input [7:0] cmd;
        input [7:0] len;
        input [63:0] payload;
        begin
            @(negedge clk);
            command_code = cmd;
            command_length = len;
            command_payload = payload;
            command_valid = 1;
            @(negedge clk);
            command_valid = 0;
        end
    endtask

    task wait_response;
        integer timeout;
        begin
            timeout = 0;
            while (!response_valid && timeout < 20) begin
                @(negedge clk);
                timeout = timeout + 1;
            end
            if (!response_valid) begin
                $display("ERROR: response timeout");
                errors = errors + 1;
            end
        end
    endtask

    task check;
        input condition;
        input [8*100-1:0] message;
        begin
            tests = tests + 1;
            if (condition) $display("OK: %0s", message);
            else begin
                $display("ERROR: %0s", message);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        rst = 0;

        // WRITE_INSTRUCTION: payload[31:0]=address, [63:32]=instruction.
        send_command(8'h01, 8'd8, 64'h00500093_00000000);
        #1;
        check(imem_write_enable && imem_write_address == 0 &&
              imem_write_data == 32'h00500093, "WRITE_INSTRUCTION fields decoded");
        wait_response();
        check(response_status == 0 && !response_data_valid, "WRITE_INSTRUCTION ACK");
        @(negedge clk);

        // Program length is expressed in bytes.
        send_command(8'h02, 8'd4, 64'h00000010);
        #1;
        check(program_length_valid && program_length_bytes == 32'h10,
              "SET_PROGRAM_LENGTH stored");
        wait_response();
        check(response_status == 0, "SET_PROGRAM_LENGTH ACK");
        @(negedge clk);

        // RUN stays enabled until the pipeline reports completion.
        send_command(8'h03, 0, 0);
        #1;
        check(run_enable, "RUN enables continuous execution");
        wait_response();
        check(response_status == 0, "RUN ACK");
        @(negedge clk);
        debug_program_done = 1;
        @(negedge clk);
        check(!run_enable, "RUN stops after program_done");
        debug_program_done = 0;

        // STEP produces a single clock-enable pulse.
        send_command(8'h04, 0, 0);
        #1;
        check(run_enable, "STEP asserts one-cycle advance enable");
        @(negedge clk);
        #1;
        check(!run_enable, "STEP pulse deasserts after one cycle");
        wait_response();
        check(response_status == 0, "STEP ACK");
        @(negedge clk);

        // READ_REGISTER request: register x5.
        send_command(8'h05, 1, 64'h05);
        #1;
        check(debug_request_valid && debug_request_type == 2'b00 &&
              debug_request_index == 5, "READ_REGISTER issues correct debug request");
        @(negedge clk);
        debug_response_data = 32'h12345678;
        debug_response_valid = 1;
        @(negedge clk);
        debug_response_valid = 0;
        wait_response();
        check(response_status == 0 && response_data_valid &&
              response_data == 32'h12345678, "READ_REGISTER returns debug data");
        @(negedge clk);

        // READ_LATCH index 0x20 = ID/EX bank, field 0.
        send_command(8'h06, 1, 64'h20);
        #1;
        check(debug_request_type == 2'b01 && debug_request_index == 32'h20,
              "READ_LATCH bank/field index preserved");
        @(negedge clk);
        debug_response_data = 32'h00000001;
        debug_response_valid = 1;
        @(negedge clk);
        debug_response_valid = 0;
        wait_response();
        check(response_data_valid && response_data == 1, "READ_LATCH returns data");
        @(negedge clk);

        // READ_MEMORY forwards the byte address to Debug Unit.
        send_command(8'h07, 4, 64'h00000064);
        #1;
        check(debug_request_type == 2'b10 && debug_request_index == 32'h64,
              "READ_MEMORY address forwarded");
        @(negedge clk);
        debug_response_data = 32'hAABBCCDD;
        debug_response_valid = 1;
        @(negedge clk);
        debug_response_valid = 0;
        wait_response();
        check(response_data_valid && response_data == 32'hAABBCCDD,
              "READ_MEMORY returns data");
        @(negedge clk);

        // READ_STATUS returns the packed status flags.
        debug_halted = 1;
        debug_pipeline_empty = 1;
        debug_memory_wait = 1;
        send_command(8'h08, 0, 0);
        wait_response();
        check(response_data_valid && response_data[0] && response_data[1] &&
              response_data[7], "READ_STATUS packs processor flags");
        @(negedge clk);
        debug_halted = 0;
        debug_memory_wait = 0;

        // RESET_CPU resets processor control but leaves IMEM write port untouched.
        send_command(8'h09, 0, 0);
        #1;
        check(cpu_reset && !program_length_valid && !run_enable,
              "RESET_CPU pulses reset and invalidates program length");
        wait_response();
        check(response_status == 0, "RESET_CPU ACK");
        @(negedge clk);

        // Reject an unaligned/out-of-range instruction address.
        send_command(8'h01, 8, 64'h00500093_00000002);
        wait_response();
        check(response_status == 8'h05 && !imem_write_enable,
              "invalid instruction address rejected");

        $display("");
        $display("========================================");
        $display("RISCV COMMAND EXECUTOR RESULTS");
        $display("TOTAL TESTS=%0d", tests);
        $display("ERRORS=%0d", errors);
        if (errors == 0) $display("RISCV COMMAND EXECUTOR: PASSED");
        else $display("RISCV COMMAND EXECUTOR: FAILED");
        $display("========================================");
        $finish;
    end
endmodule
