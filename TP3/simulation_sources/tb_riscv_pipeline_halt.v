`timescale 1ns / 1ps

module tb_riscv_pipeline_halt;

    reg clk;
    reg rst;
    reg run_enable;

    wire [31:0] debug_pc;
    wire debug_halted;
    wire debug_pipeline_empty;
    wire debug_memory_error;
    wire debug_illegal_instruction;

    integer errors;
    reg [31:0] pc_when_halted;

    riscv_pipeline #(
        .IMEM_ADDR_WIDTH(8),
        .DMEM_ADDR_WIDTH(8),
        .IMEM_INIT_FILE("")
    ) dut (
        .clk(clk),
        .rst(rst),
        .run_enable(run_enable),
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
        .debug_pipeline_empty(debug_pipeline_empty)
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
        errors = 0;
        pc_when_halted = 32'b0;

        // Program:
        // 00: ADDI x1,x0,10
        // 04: ADDI x2,x0,20
        // 08: ADD  x3,x1,x2
        // 0C: HALT (custom-0 instruction, 0x0000000B)
        // 10: ADDI x4,x0,99  ; must never execute
        // 14: NOP
        dut.if_inst.imem_inst.mem[0] = 32'h00A00093;
        dut.if_inst.imem_inst.mem[1] = 32'h01400113;
        dut.if_inst.imem_inst.mem[2] = 32'h002081B3;
        dut.if_inst.imem_inst.mem[3] = 32'h0000000B;
        dut.if_inst.imem_inst.mem[4] = 32'h06300213;
        dut.if_inst.imem_inst.mem[5] = 32'h00000013;

        repeat (2) @(posedge clk);
        #1;
        @(negedge clk);
        rst = 1'b0;
        run_enable = 1'b1;

        // Wait a bounded number of cycles for HALT and pipeline drain.
        begin : wait_for_halt
            integer cycle;
            for (cycle = 0; cycle < 30 && !debug_halted; cycle = cycle + 1) begin
                @(posedge clk);
                #1;
            end
        end

        check(debug_halted,
              "HALT was recognized and execution reached halted state");
        check(debug_pipeline_empty,
              "all pipeline stages are empty after HALT");
        check(dut.id_inst.register_file_inst.regs[1] === 32'd10,
              "instruction before HALT wrote x1");
        check(dut.id_inst.register_file_inst.regs[2] === 32'd20,
              "instruction before HALT wrote x2");
        check(dut.id_inst.register_file_inst.regs[3] === 32'd30,
              "older dependent ADD completed before HALT");
        check(dut.id_inst.register_file_inst.regs[4] === 32'd0,
              "instruction after HALT did not execute");
        check(!debug_memory_error,
              "no data-memory access error");
        check(!debug_illegal_instruction,
              "HALT is not reported as an illegal instruction");

        pc_when_halted = debug_pc;
        repeat (5) @(posedge clk);
        #1;
        check(debug_halted && debug_pipeline_empty,
              "halted state and empty pipeline remain asserted");
        check(debug_pc === pc_when_halted,
              "program counter remains stopped after HALT");

        if (errors == 0) begin
            $display("TOTAL TESTS=10 ERRORS=0");
            $display("RISCV PIPELINE HALT: integration test passed");
        end
        else begin
            $display("TOTAL TESTS=10 ERRORS=%0d", errors);
            $display("RISCV PIPELINE HALT: integration test failed");
        end
        $finish;
    end

endmodule
