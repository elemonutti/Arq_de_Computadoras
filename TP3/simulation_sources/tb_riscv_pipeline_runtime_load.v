`timescale 1ns / 1ps

module tb_riscv_pipeline_runtime_load;

    reg clk;
    reg rst;
    reg run_enable;

    reg program_length_valid;
    reg [31:0] program_length_bytes;

    reg imem_write_enable;
    reg [31:0] imem_write_address;
    reg [31:0] imem_write_data;

    wire [31:0] debug_pc;
    wire debug_if_valid;
    wire debug_id_valid;
    wire debug_ex_valid;
    wire debug_mem_valid;
    wire debug_wb_valid;
    wire debug_memory_error;
    wire debug_illegal_instruction;
    wire debug_pipeline_empty;
    wire debug_program_done;

    integer tests;
    integer errors;
    integer i;

    // Four-instruction program:
    // 0x00: addi x1, x0, 5
    // 0x04: addi x2, x0, 7
    // 0x08: add  x3, x1, x2
    // 0x0C: addi x4, x3, 1
    // Expected: x1=5, x2=7, x3=12, x4=13
    reg [31:0] program_words [0:3];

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
        .debug_pc(debug_pc),
        .debug_if_valid(debug_if_valid),
        .debug_id_valid(debug_id_valid),
        .debug_ex_valid(debug_ex_valid),
        .debug_mem_valid(debug_mem_valid),
        .debug_wb_valid(debug_wb_valid),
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

    initial begin
        clk = 1'b0;
        rst = 1'b1;
        run_enable = 1'b0;
        program_length_valid = 1'b0;
        program_length_bytes = 32'd0;
        imem_write_enable = 1'b0;
        imem_write_address = 32'd0;
        imem_write_data = 32'd0;
        tests = 0;
        errors = 0;

        program_words[0] = 32'h00500093;
        program_words[1] = 32'h00700113;
        program_words[2] = 32'h002081B3;
        program_words[3] = 32'h00118213;

        // Synchronous reset.
        repeat (2) @(posedge clk);
        #1;
        @(negedge clk);
        rst = 1'b0;

        $display("");
        $display("TEST 1: Processor remains stopped before programming");
        check(debug_pc === 32'h00000000, "PC starts at zero");
        check(run_enable === 1'b0, "processor execution is disabled");
        check(debug_if_valid === 1'b0, "IF/ID starts invalid");

        // Program the four instructions through the runtime write port.
        $display("");
        $display("TEST 2: Runtime program loading");

        for (i = 0; i < 4; i = i + 1) begin
            @(negedge clk);
            imem_write_enable = 1'b1;
            imem_write_address = i * 4;
            imem_write_data = program_words[i];

            @(posedge clk);
            #1;

            tests = tests + 1;
            if (dut.if_inst.imem_inst.mem[i] === program_words[i])
                $display("OK: instruction %0d written at byte address %h", i, i * 4);
            else begin
                $display("ERROR: instruction %0d was not written correctly", i);
                errors = errors + 1;
            end

            check(debug_pc === 32'h00000000,
                  "PC remains frozen during runtime programming");
            check(debug_if_valid === 1'b0 &&
                  debug_id_valid === 1'b0 &&
                  debug_ex_valid === 1'b0 &&
                  debug_mem_valid === 1'b0 &&
                  debug_wb_valid === 1'b0,
                  "pipeline stages remain empty during programming");
        end

        @(negedge clk);
        imem_write_enable = 1'b0;
        imem_write_address = 32'd0;
        imem_write_data = 32'd0;

        // Declare the exact program size: four 32-bit instructions = 16 bytes.
        program_length_bytes = 32'd16;
        program_length_valid = 1'b1;

        $display("");
        $display("TEST 3: Verify complete program contents");
        for (i = 0; i < 4; i = i + 1)
            check(dut.if_inst.imem_inst.mem[i] === program_words[i],
                  "program word matches uploaded instruction");

        check(debug_pc === 32'h00000000,
              "PC remains at entry point after programming");

        // Start normal continuous execution of the dynamically loaded program.
        $display("");
        $display("TEST 4: Execute dynamically loaded program");
        run_enable = 1'b1;

        // The program-end controller should stop fetching and drain the pipeline.
        repeat (30) @(posedge clk);
        #1;

        @(negedge clk);
        run_enable = 1'b0;

        check(dut.id_inst.register_file_inst.regs[1] === 32'd5,
              "x1 = 5 after executing uploaded program");
        check(dut.id_inst.register_file_inst.regs[2] === 32'd7,
              "x2 = 7 after executing uploaded program");
        check(dut.id_inst.register_file_inst.regs[3] === 32'd12,
              "x3 = 12 after forwarded ADD");
        check(dut.id_inst.register_file_inst.regs[4] === 32'd13,
              "x4 = 13 after dependent ADDI");

        $display("");
        $display("TEST 5: Program completion and diagnostics");
        check(debug_program_done === 1'b1,
              "program-end controller reports completion");
        check(debug_pipeline_empty === 1'b1,
              "pipeline is empty after program completion");
        check(debug_memory_error === 1'b0,
              "no data-memory access error");
        check(debug_illegal_instruction === 1'b0,
              "no illegal instruction detected");

        $display("");
        $display("========================================");
        $display("RUNTIME PROGRAM LOAD/EXECUTION RESULTS");
        $display("========================================");
        $display("TOTAL TESTS=%0d", tests);
        $display("ERRORS=%0d", errors);

        if (errors == 0)
            $display("RISCV PIPELINE RUNTIME LOAD: PASSED");
        else
            $display("RISCV PIPELINE RUNTIME LOAD: FAILED");

        $finish;
    end

endmodule
