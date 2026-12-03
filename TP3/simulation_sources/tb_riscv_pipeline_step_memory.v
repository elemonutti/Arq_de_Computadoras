`timescale 1ns / 1ps

module tb_riscv_pipeline_step_memory;

    reg clk;
    reg rst;
    reg run_enable;

    wire [31:0] debug_pc;
    wire debug_memory_error;
    wire debug_illegal_instruction;
    wire debug_load_use_hazard;
    wire debug_memory_wait;

    integer errors;
    integer tests;
    integer step_count;
    integer i;

    reg saw_load_use;
    reg saw_memory_wait;

    reg [2047:0] held_state;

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
        .debug_illegal_instruction(debug_illegal_instruction),
        .debug_load_use_hazard(debug_load_use_hazard),
        .debug_memory_wait(debug_memory_wait)
    );

    always #5 clk = ~clk;

    // ------------------------------------------------
    // Snapshot of processor state
    // ------------------------------------------------

    wire [2047:0] processor_state;

    assign processor_state = {

        debug_pc,

        // IF/ID
        dut.if_id_valid,
        dut.if_id_pc,
        dut.if_id_pc4,
        dut.if_id_instruction,

        // IF request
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
        dut.id_ex_mem_read,
        dut.id_ex_mem_write,

        // EX/MEM
        dut.ex_mem_valid,
        dut.ex_mem_pc4,
        dut.ex_mem_alu_result,
        dut.ex_mem_store_data,
        dut.ex_mem_rd,
        dut.ex_mem_mem_read,
        dut.ex_mem_mem_write,

        // MEM/WB
        dut.mem_wb_valid,
        dut.mem_wb_pc4,
        dut.mem_wb_alu_result,
        dut.mem_wb_memory_data,
        dut.mem_wb_rd,
        dut.mem_wb_reg_write,

        // Register File
        dut.id_inst.register_file_inst.regs[1],
        dut.id_inst.register_file_inst.regs[2],
        dut.id_inst.register_file_inst.regs[3],
        dut.id_inst.register_file_inst.regs[4],

        // Data Memory: address 100 = word 25
        dut.mem_inst.data_mem_inst.mem[25],
        dut.mem_inst.data_mem_inst.read_data,
        dut.mem_inst.data_mem_inst.read_valid,
        dut.mem_inst.data_mem_inst.access_error,

        // Memory control
        dut.mem_inst.load_pending,

        // Pipeline Control
        dut.halted,
        dut.control_inst.halt_pending,
        dut.program_done,
        dut.program_end_pending,
        dut.control_inst.redirect_flush_pending,
        dut.control_inst.program_end_capture_pending,
        dut.control_inst.program_end_drain_pending
    };

    // ------------------------------------------------
    // Check frozen state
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
                        "ERROR: state changed while paused at step %0d",
                        step_count
                    );
                    errors = errors + 1;
                end
            end
        end
    endtask

    // ------------------------------------------------
    // Execute exactly one global pipeline cycle
    // ------------------------------------------------

    task single_step;
        begin
            @(negedge clk);

            // Observe pending hazards before the step.
            if (debug_load_use_hazard)
                saw_load_use = 1'b1;

            if (debug_memory_wait)
                saw_memory_wait = 1'b1;

            run_enable = 1'b1;

            @(posedge clk);
            #1;

            run_enable = 1'b0;
            step_count = step_count + 1;

            $display(
                "STEP %0d | PC=%h | load_hazard=%b | memory_wait=%b | x3=%h",
                step_count,
                debug_pc,
                debug_load_use_hazard,
                debug_memory_wait,
                dut.id_inst.register_file_inst.regs[3]
            );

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

        saw_load_use = 0;
        saw_memory_wait = 0;

        // ------------------------------------------------
        // Program:
        //
        // 0x00: addi x1,x0,100
        // 0x04: addi x2,x0,42
        // 0x08: sw   x2,0(x1)
        // 0x0C: lw   x3,0(x1)
        // 0x10: addi x4,x3,1
        // ------------------------------------------------

        dut.if_inst.imem_inst.mem[0] = 32'h06400093;
        dut.if_inst.imem_inst.mem[1] = 32'h02A00113;
        dut.if_inst.imem_inst.mem[2] = 32'h0020A023;
        dut.if_inst.imem_inst.mem[3] = 32'h0000A183;
        dut.if_inst.imem_inst.mem[4] = 32'h00118213;

        for (i = 5; i < 256; i = i + 1)
            dut.if_inst.imem_inst.mem[i] = 32'h00000013;

        // ------------------------------------------------
        // Reset
        // ------------------------------------------------

        repeat (2) @(posedge clk);
        #1;

        @(negedge clk);
        rst = 0;

        // ------------------------------------------------
        // TEST 1: Initial freeze
        // ------------------------------------------------

        $display("");
        $display("TEST 1: Initial freeze");

        check_frozen();

        // ------------------------------------------------
        // TEST 2: Step-by-step execution
        // ------------------------------------------------

        $display("");
        $display("TEST 2: LOAD/STORE step-by-step execution");

        repeat (30)
            single_step();

        // ------------------------------------------------
        // TEST 3: Register values
        // ------------------------------------------------

        $display("");
        $display("TEST 3: Register values");

        tests = tests + 1;
        if (dut.id_inst.register_file_inst.regs[1] === 32'd100)
            $display("OK: x1 = 100");
        else begin
            $display("ERROR: x1 expected 100, got %h",
                     dut.id_inst.register_file_inst.regs[1]);
            errors = errors + 1;
        end

        tests = tests + 1;
        if (dut.id_inst.register_file_inst.regs[2] === 32'd42)
            $display("OK: x2 = 42");
        else begin
            $display("ERROR: x2 expected 42, got %h",
                     dut.id_inst.register_file_inst.regs[2]);
            errors = errors + 1;
        end

        tests = tests + 1;
        if (dut.id_inst.register_file_inst.regs[3] === 32'd42)
            $display("OK: x3 = 42 (loaded from memory)");
        else begin
            $display("ERROR: x3 expected 42, got %h",
                     dut.id_inst.register_file_inst.regs[3]);
            errors = errors + 1;
        end

        tests = tests + 1;
        if (dut.id_inst.register_file_inst.regs[4] === 32'd43)
            $display("OK: x4 = 43 (dependent ADDI)");
        else begin
            $display("ERROR: x4 expected 43, got %h",
                     dut.id_inst.register_file_inst.regs[4]);
            errors = errors + 1;
        end

        // ------------------------------------------------
        // TEST 4: Data Memory
        // ------------------------------------------------

        $display("");
        $display("TEST 4: Data Memory");

        tests = tests + 1;
        if (dut.mem_inst.data_mem_inst.mem[25] === 32'd42)
            $display("OK: SW stored 42 at byte address 100");
        else begin
            $display("ERROR: memory[25] expected 42, got %h",
                     dut.mem_inst.data_mem_inst.mem[25]);
            errors = errors + 1;
        end

        // ------------------------------------------------
        // TEST 5: Hazard detection
        // ------------------------------------------------

        $display("");
        $display("TEST 5: Pipeline hazards");

        tests = tests + 1;
        if (saw_load_use)
            $display("OK: load-use hazard detected");
        else begin
            $display("ERROR: load-use hazard was not observed");
            errors = errors + 1;
        end

        tests = tests + 1;
        if (saw_memory_wait)
            $display("OK: synchronous memory wait detected");
        else begin
            $display("ERROR: memory wait was not observed");
            errors = errors + 1;
        end

        // ------------------------------------------------
        // TEST 6: Diagnostics
        // ------------------------------------------------

        $display("");
        $display("TEST 6: Diagnostics");

        tests = tests + 1;
        if (!debug_memory_error)
            $display("OK: no data memory error");
        else begin
            $display("ERROR: data memory error");
            errors = errors + 1;
        end

        tests = tests + 1;
        if (!debug_illegal_instruction)
            $display("OK: no illegal instruction");
        else begin
            $display("ERROR: illegal instruction");
            errors = errors + 1;
        end

        // ------------------------------------------------
        // FINAL REPORT
        // ------------------------------------------------

        $display("");
        $display("================================");
        $display("STEP-BY-STEP MEMORY TEST RESULTS");
        $display("================================");

        $display("TOTAL TESTS=%0d", tests);
        $display("ERRORS=%0d", errors);

        if (errors == 0)
            $display("RISCV PIPELINE STEP MEMORY: PASSED");
        else
            $display("RISCV PIPELINE STEP MEMORY: FAILED");

        $finish;

    end

endmodule
