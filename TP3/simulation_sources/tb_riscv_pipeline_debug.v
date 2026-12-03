`timescale 1ns / 1ps

module tb_riscv_pipeline_debug;
    reg clk, rst, run_enable;
    reg program_length_valid;
    reg [31:0] program_length_bytes;
    reg imem_write_enable;
    reg [31:0] imem_write_address, imem_write_data;

    reg debug_request_valid;
    reg [1:0] debug_request_type;
    reg [31:0] debug_request_index;
    wire debug_request_ready;
    wire debug_response_valid;
    wire [31:0] debug_response_data;
    wire debug_response_error;
    wire debug_busy;

    wire [31:0] debug_pc;
    wire debug_memory_error, debug_illegal_instruction;
    wire debug_pipeline_empty, debug_program_done;

    integer tests, errors, i;
    reg [31:0] program_words [0:4];

    riscv_pipeline #(
        .IMEM_ADDR_WIDTH(8),
        .DMEM_ADDR_WIDTH(8),
        .IMEM_INIT_FILE("")
    ) dut (
        .clk(clk),
        .rst(rst),
        .run_enable(run_enable),
        .program_length_valid(program_length_valid),
        .program_length_bytes(program_length_bytes),
        .imem_write_enable(imem_write_enable),
        .imem_write_address(imem_write_address),
        .imem_write_data(imem_write_data),
        .debug_request_valid(debug_request_valid),
        .debug_request_type(debug_request_type),
        .debug_request_index(debug_request_index),
        .debug_request_ready(debug_request_ready),
        .debug_response_valid(debug_response_valid),
        .debug_response_data(debug_response_data),
        .debug_response_error(debug_response_error),
        .debug_busy(debug_busy),
        .debug_pc(debug_pc),
        .debug_memory_error(debug_memory_error),
        .debug_illegal_instruction(debug_illegal_instruction),
        .debug_pipeline_empty(debug_pipeline_empty),
        .debug_program_done(debug_program_done)
    );

    always #5 clk = ~clk;

    task check;
        input condition;
        input [8*100-1:0] label_text;
        begin
            tests = tests + 1;
            if (condition === 1'b1)
                $display("OK: %0s", label_text);
            else begin
                $display("ERROR: %0s", label_text);
                errors = errors + 1;
            end
        end
    endtask

    task query;
        input [1:0] qtype;
        input [31:0] qindex;
        input [31:0] expected_data;
        input expected_error;
        input [8*100-1:0] label_text;
        begin
            @(negedge clk);
            debug_request_type = qtype;
            debug_request_index = qindex;
            debug_request_valid = 1'b1;

            while (debug_request_ready !== 1'b1)
                @(negedge clk);

            @(posedge clk);
            #1;
            debug_request_valid = 1'b0;

            while (debug_response_valid !== 1'b1) begin
                @(posedge clk);
                #1;
            end

            tests = tests + 1;
            if ((debug_response_data === expected_data) &&
                (debug_response_error === expected_error))
                $display("OK: %0s | data=%h error=%b", label_text,
                         debug_response_data, debug_response_error);
            else begin
                $display("ERROR: %0s | data=%h expected=%h error=%b expected_error=%b",
                         label_text, debug_response_data, expected_data,
                         debug_response_error, expected_error);
                errors = errors + 1;
            end

            @(negedge clk);
        end
    endtask

    initial begin
        clk = 0;
        rst = 1;
        run_enable = 0;
        program_length_valid = 0;
        program_length_bytes = 0;
        imem_write_enable = 0;
        imem_write_address = 0;
        imem_write_data = 0;
        debug_request_valid = 0;
        debug_request_type = 0;
        debug_request_index = 0;
        tests = 0;
        errors = 0;

        // Program:
        // addi x1,x0,100
        // addi x2,x0,42
        // sw   x2,0(x1)
        // lw   x3,0(x1)
        // addi x4,x3,1
        program_words[0] = 32'h06400093;
        program_words[1] = 32'h02A00113;
        program_words[2] = 32'h0020A023;
        program_words[3] = 32'h0000A183;
        program_words[4] = 32'h00118213;

        repeat (2) @(posedge clk);
        #1;
        @(negedge clk);
        rst = 0;

        $display("");
        $display("TEST 1: Runtime program loading");
        for (i = 0; i < 5; i = i + 1) begin
            @(negedge clk);
            imem_write_enable = 1;
            imem_write_address = i * 4;
            imem_write_data = program_words[i];
            @(posedge clk);
            #1;
            check(dut.if_inst.imem_inst.mem[i] === program_words[i],
                  "instruction programmed successfully");
        end

        @(negedge clk);
        imem_write_enable = 0;
        imem_write_address = 0;
        imem_write_data = 0;
        program_length_bytes = 20;
        program_length_valid = 1;

        $display("");
        $display("TEST 2: Debug requests are blocked during execution");
        run_enable = 1;
        debug_request_type = 0;
        debug_request_index = 1;
        debug_request_valid = 1;
        #1;
        check(debug_request_ready === 1'b0,
              "debug request is not accepted while CPU is running");
        @(negedge clk);
        debug_request_valid = 0;

        $display("");
        $display("TEST 3: Execute program and pause for inspection");
        i = 0;
        while ((debug_program_done !== 1'b1) && (i < 80)) begin
            @(posedge clk);
            #1;
            i = i + 1;
        end
        @(negedge clk);
        run_enable = 0;
        check(debug_program_done === 1'b1, "program completed");
        check(debug_pipeline_empty === 1'b1, "pipeline is empty");

        $display("");
        $display("TEST 4: Read architectural registers");
        query(2'b00, 32'd1, 32'd100, 1'b0, "debug reads x1 = 100");
        query(2'b00, 32'd2, 32'd42, 1'b0, "debug reads x2 = 42");
        query(2'b00, 32'd3, 32'd42, 1'b0, "debug reads x3 = 42");
        query(2'b00, 32'd4, 32'd43, 1'b0, "debug reads x4 = 43");
        query(2'b00, 32'd0, 32'd0, 1'b0, "debug reads x0 as zero");

        $display("");
        $display("TEST 5: Read pipeline latch fields");
        query(2'b01, 32'd0, 32'd0, 1'b0, "IF/ID valid field is zero after drain");
        query(2'b01, 32'd32, 32'd0, 1'b0, "ID/EX valid field is zero after drain");
        query(2'b01, 32'd64, 32'd0, 1'b0, "EX/MEM valid field is zero after drain");
        query(2'b01, 32'd96, 32'd0, 1'b0, "MEM/WB valid field is zero after drain");
        query(2'b01, 32'd4, 32'd0, 1'b1, "invalid IF/ID field is rejected");

        $display("");
        $display("TEST 6: Read Data Memory");
        query(2'b10, 32'd100, 32'd42, 1'b0, "debug reads memory word at byte address 100");
        query(2'b10, 32'd101, 32'd0, 1'b1, "unaligned debug memory address is rejected");
        query(2'b10, 32'h00000400, 32'd0, 1'b1, "out-of-range debug memory address is rejected");

        $display("");
        $display("TEST 7: Diagnostics");
        check(debug_memory_error === 1'b0, "no CPU data-memory access error");
        check(debug_illegal_instruction === 1'b0, "no illegal instruction");
        check(debug_busy === 1'b0, "Debug Unit is idle after responses");

        $display("");
        $display("====================================");
        $display("RISCV PIPELINE DEBUG UNIT TEST RESULTS");
        $display("====================================");
        $display("TOTAL TESTS=%0d", tests);
        $display("ERRORS=%0d", errors);
        if (errors == 0)
            $display("RISCV PIPELINE DEBUG UNIT: PASSED");
        else
            $display("RISCV PIPELINE DEBUG UNIT: FAILED");
        $finish;
    end
endmodule
