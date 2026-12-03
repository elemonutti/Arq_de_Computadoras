`timescale 1ns / 1ps

module tb_riscv_pipeline_program_end;

    reg clk;
    reg rst;
    reg run_enable;
    reg program_length_valid;
    reg [31:0] program_length_bytes;

    wire [31:0] debug_pc;
    wire debug_halted;
    wire debug_pipeline_empty;
    wire debug_program_done;
    wire debug_program_end_pending;
    wire debug_memory_error;
    wire debug_illegal_instruction;

    integer errors;
    reg [31:0] pc_when_done;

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
        .debug_pc(debug_pc),
        .debug_if_instruction(),
        .debug_if_valid(),
        .debug_id_valid(),
        .debug_ex_valid(),
        .debug_mem_valid(),
        .debug_wb_valid(),
        .debug_wb_reg_write(),
        .debug_wb_rd(),
        .debug_wb_data(),
        .debug_load_use_hazard(),
        .debug_memory_wait(),
        .debug_redirect(),
        .debug_memory_error(debug_memory_error),
        .debug_illegal_instruction(debug_illegal_instruction),
        .debug_halted(debug_halted),
        .debug_pipeline_empty(debug_pipeline_empty),
        .debug_program_done(debug_program_done),
        .debug_program_end_pending(debug_program_end_pending)
    );

    always #5 clk = ~clk;

    task check;
        input condition;
        input [255:0] message;
        begin
            if (condition !== 1'b1) begin
                $display("ERROR: %0s", message);
                errors = errors + 1;
            end
            else begin
                $display("OK: %0s", message);
            end
        end
    endtask

    initial begin
        clk = 1'b0;
        rst = 1'b1;
        run_enable = 1'b0;
        program_length_valid = 1'b0;
        program_length_bytes = 32'd0;
        errors = 0;
        pc_when_done = 32'd0;

        // Program length = 16 bytes: four instructions at 0x00..0x0C.
        // No HALT instruction is present.
        // 00: ADDI x1,x0,10
        // 04: ADDI x2,x0,20
        // 08: ADD  x3,x1,x2
        // 0C: ADDI x4,x3,1
        // 10: outside the loaded program; must not execute.
        dut.if_inst.imem_inst.mem[0] = 32'h00A00093;
        dut.if_inst.imem_inst.mem[1] = 32'h01400113;
        dut.if_inst.imem_inst.mem[2] = 32'h002081B3;
        dut.if_inst.imem_inst.mem[3] = 32'h00118213;
        dut.if_inst.imem_inst.mem[4] = 32'h06300293;

        repeat (2) @(posedge clk);
        #1;
        @(negedge clk);
        rst = 1'b0;
        program_length_bytes = 32'd16;
        program_length_valid = 1'b1;
        run_enable = 1'b1;

        begin : wait_for_done
            integer cycle;
            for (cycle = 0; cycle < 40 && !debug_program_done; cycle = cycle + 1) begin
                @(posedge clk);
                #1;
            end
        end

        check(debug_program_done,
              "program end was detected without an explicit HALT");
        check(debug_pipeline_empty,
              "pipeline is empty after end-of-program drain");
        check(!debug_halted,
              "end-of-program completion is distinct from HALT instruction");
        check(dut.id_inst.register_file_inst.regs[1] === 32'd10,
              "first instruction completed and wrote x1");
        check(dut.id_inst.register_file_inst.regs[2] === 32'd20,
              "second instruction completed and wrote x2");
        check(dut.id_inst.register_file_inst.regs[3] === 32'd30,
              "dependent ADD completed and wrote x3");
        check(dut.id_inst.register_file_inst.regs[4] === 32'd31,
              "last loaded instruction completed and wrote x4");
        check(dut.id_inst.register_file_inst.regs[5] === 32'd0,
              "instruction beyond program length did not execute");
        check(!debug_memory_error,
              "no data-memory access error");
        check(!debug_illegal_instruction,
              "program end did not create an illegal instruction");

        pc_when_done = debug_pc;
        repeat (5) @(posedge clk);
        #1;
        check(debug_program_done && debug_pipeline_empty,
              "program-done state and empty pipeline remain asserted");
        check(debug_pc === pc_when_done,
              "PC remains stopped after end-of-program");

        if (errors == 0) begin
            $display("TOTAL TESTS=11 ERRORS=0");
            $display("RISCV PIPELINE PROGRAM END: integration test passed");
        end
        else begin
            $display("TOTAL TESTS=11 ERRORS=%0d", errors);
            $display("RISCV PIPELINE PROGRAM END: integration test failed");
        end
        $finish;
    end
endmodule
