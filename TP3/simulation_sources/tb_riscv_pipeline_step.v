
`timescale 1ns / 1ps

module tb_riscv_pipeline_step;

    reg clk;
    reg rst;
    reg run_enable;

    wire [31:0] debug_pc;
    wire debug_memory_error;
    wire debug_illegal_instruction;

    integer errors;
    integer tests;
    integer step_count;
    integer i;

    reg [1023:0] held_state;

    // ------------------------------------------------
    // DUT
    // ------------------------------------------------

    riscv_pipeline #(
        .IMEM_ADDR_WIDTH(8),
        .DMEM_ADDR_WIDTH(8),
        .IMEM_INIT_FILE("")
    ) dut (
        .clk(clk),
        .rst(rst),
        .run_enable(run_enable),
        .debug_pc(debug_pc),
        .debug_memory_error(debug_memory_error),
        .debug_illegal_instruction(debug_illegal_instruction)
    );

    always #5 clk = ~clk;

    // ------------------------------------------------
    // Snapshot of sequential processor state
    // ------------------------------------------------

    wire [1023:0] processor_state;

    assign processor_state = {
        debug_pc,

        // IF/ID
        dut.if_id_valid,
        dut.if_id_pc,
        dut.if_id_pc4,
        dut.if_id_instruction,

        // IF request tracking
        dut.if_inst.request_pc,
        dut.if_inst.request_pc4,
        dut.if_inst.request_valid,

        // ID/EX
        dut.id_ex_valid,
        dut.id_ex_pc,
        dut.id_ex_pc4,
        dut.id_ex_rs1_value,
        dut.id_ex_rs2_value,
        dut.id_ex_immediate,
        dut.id_ex_rs1,
        dut.id_ex_rs2,
        dut.id_ex_rd,

        // EX/MEM
        dut.ex_mem_valid,
        dut.ex_mem_pc4,
        dut.ex_mem_alu_result,
        dut.ex_mem_store_data,
        dut.ex_mem_rd,

        // MEM/WB
        dut.mem_wb_valid,
        dut.mem_wb_pc4,
        dut.mem_wb_alu_result,
        dut.mem_wb_memory_data,
        dut.mem_wb_rd,

        // Register File
        dut.id_inst.register_file_inst.regs[1],
        dut.id_inst.register_file_inst.regs[2],
        dut.id_inst.register_file_inst.regs[3],
        dut.id_inst.register_file_inst.regs[4],

        // Data Memory
        dut.mem_inst.data_mem_inst.mem[0],
        dut.mem_inst.data_mem_inst.mem[1],
        dut.mem_inst.data_mem_inst.mem[2],
        dut.mem_inst.data_mem_inst.mem[3],
        dut.mem_inst.data_mem_inst.read_data,
        dut.mem_inst.data_mem_inst.read_valid,
        dut.mem_inst.data_mem_inst.access_error,

        // Internal control state
        dut.mem_inst.load_pending,
        dut.halted,
        dut.control_inst.halt_pending,
        dut.program_done,
        dut.program_end_pending,
        dut.control_inst.redirect_flush_pending,
        dut.control_inst.program_end_capture_pending,
        dut.control_inst.program_end_drain_pending
    };

    // ------------------------------------------------
    // Test: freeze processor
    // ------------------------------------------------

    task check_frozen;
        integer k;
        begin
            held_state = processor_state;

            for (k = 0; k < 3; k = k + 1) begin
                @(posedge clk);
                #1;

                tests = tests + 1;

                if (processor_state !== held_state) begin
                    $display(
                        "ERROR: processor changed while run_enable=0"
                    );
                    errors = errors + 1;
                end
            end
        end
    endtask

    // ------------------------------------------------
    // Test: one single clock advancement
    // ------------------------------------------------

    task single_step;
        begin
            @(negedge clk);
            run_enable = 1'b1;

            @(posedge clk);
            #1;

            run_enable = 1'b0;
            step_count = step_count + 1;

            tests = tests + 1;

            if (debug_pc !== (step_count * 32'd4)) begin
                $display(
                    "ERROR: PC after step %0d: expected %h, got %h",
                    step_count,
                    step_count * 32'd4,
                    debug_pc
                );
                errors = errors + 1;
            end
            else begin
                $display(
                    "OK: single step %0d | PC=%h",
                    step_count,
                    debug_pc
                );
            end

            check_frozen();
        end
    endtask

    // ------------------------------------------------
    // Main test
    // ------------------------------------------------

    initial begin

        clk = 0;
        rst = 1;
        run_enable = 0;

        errors = 0;
        tests = 0;
        step_count = 0;

        // Program:
        // 0x00: addi x1,x0,5
        // 0x04: addi x2,x0,7
        // 0x08: add  x3,x1,x2
        // 0x0C: addi x4,x3,1
        // Remaining positions: NOP

        dut.if_inst.imem_inst.mem[0] = 32'h00500093;
        dut.if_inst.imem_inst.mem[1] = 32'h00700113;
        dut.if_inst.imem_inst.mem[2] = 32'h002081B3;
        dut.if_inst.imem_inst.mem[3] = 32'h00118213;

        for (i = 4; i < 256; i = i + 1)
            dut.if_inst.imem_inst.mem[i] = 32'h00000013;

        // Reset
        repeat (2) @(posedge clk);
        #1;

        @(negedge clk);
        rst = 0;

        // --------------------------------------------
        // Initial freeze
        // --------------------------------------------

        $display("");
        $display("TEST 1: Initial freeze");

        check_frozen();

        // --------------------------------------------
        // Individual steps
        // --------------------------------------------

        $display("");
        $display("TEST 2: Single-step execution");

        repeat (12)
            single_step();

        // --------------------------------------------
        // Architectural results
        // --------------------------------------------

        $display("");
        $display("TEST 3: Final register values");

        tests = tests + 1;
        if (dut.id_inst.register_file_inst.regs[1] === 32'd5)
            $display("OK: x1 = 5");
        else begin
            $display("ERROR: x1 expected 5, got %h",
                     dut.id_inst.register_file_inst.regs[1]);
            errors = errors + 1;
        end

        tests = tests + 1;
        if (dut.id_inst.register_file_inst.regs[2] === 32'd7)
            $display("OK: x2 = 7");
        else begin
            $display("ERROR: x2 expected 7, got %h",
                     dut.id_inst.register_file_inst.regs[2]);
            errors = errors + 1;
        end

        tests = tests + 1;
        if (dut.id_inst.register_file_inst.regs[3] === 32'd12)
            $display("OK: x3 = 12");
        else begin
            $display("ERROR: x3 expected 12, got %h",
                     dut.id_inst.register_file_inst.regs[3]);
            errors = errors + 1;
        end

        tests = tests + 1;
        if (dut.id_inst.register_file_inst.regs[4] === 32'd13)
            $display("OK: x4 = 13");
        else begin
            $display("ERROR: x4 expected 13, got %h",
                     dut.id_inst.register_file_inst.regs[4]);
            errors = errors + 1;
        end

        // --------------------------------------------
        // Additional checks
        // --------------------------------------------

        tests = tests + 1;
        if ((dut.id_inst.rs1_addr == 5'd0) &&
            (dut.id_inst.rs2_addr == 5'd0) &&
            (dut.id_inst.rs1_value === 32'd0) &&
            (dut.id_inst.rs2_value === 32'd0)) begin
            $display("OK: x0 always reads as zero");
        end
        else begin
            $display("ERROR: x0 does not read as zero");
            errors = errors + 1;
        end

        tests = tests + 1;
        if (!debug_memory_error)
            $display("OK: no data memory error");
        else begin
            $display("ERROR: unexpected memory error");
            errors = errors + 1;
        end

        tests = tests + 1;
        if (!debug_illegal_instruction)
            $display("OK: no illegal instruction");
        else begin
            $display("ERROR: illegal instruction detected");
            errors = errors + 1;
        end

        // --------------------------------------------
        // Final report
        // --------------------------------------------

        $display("");
        $display("==============================");
        $display("STEP-BY-STEP TEST RESULTS");
        $display("==============================");

        $display("TOTAL TESTS=%0d", tests);
        $display("ERRORS=%0d", errors);

        if (errors == 0)
            $display("RISCV PIPELINE STEP: PASSED");
        else
            $display("RISCV PIPELINE STEP: FAILED");

        $finish;
    end

endmodule
