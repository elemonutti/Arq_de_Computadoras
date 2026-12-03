`timescale 1ns / 1ps

module tb_riscv_pipeline_jumps;

    reg clk, rst, run_enable;

    wire [31:0] debug_pc, debug_if_instruction, debug_wb_data;
    wire debug_if_valid, debug_id_valid, debug_ex_valid, debug_mem_valid;
    wire debug_wb_valid, debug_wb_reg_write;
    wire [4:0] debug_wb_rd;
    wire debug_load_use_hazard, debug_memory_wait, debug_redirect;
    wire debug_memory_error, debug_illegal_instruction;

    integer errors;
    integer redirects_seen;

    riscv_pipeline #(
        .IMEM_ADDR_WIDTH(8),
        .DMEM_ADDR_WIDTH(8),
        .IMEM_INIT_FILE("")
    ) dut (
        .clk(clk), .rst(rst), .run_enable(run_enable),
        .debug_pc(debug_pc),
        .debug_if_instruction(debug_if_instruction),
        .debug_if_valid(debug_if_valid),
        .debug_id_valid(debug_id_valid),
        .debug_ex_valid(debug_ex_valid),
        .debug_mem_valid(debug_mem_valid),
        .debug_wb_valid(debug_wb_valid),
        .debug_wb_reg_write(debug_wb_reg_write),
        .debug_wb_rd(debug_wb_rd),
        .debug_wb_data(debug_wb_data),
        .debug_load_use_hazard(debug_load_use_hazard),
        .debug_memory_wait(debug_memory_wait),
        .debug_redirect(debug_redirect),
        .debug_memory_error(debug_memory_error),
        .debug_illegal_instruction(debug_illegal_instruction)
    );

    always #5 clk = ~clk;

    always @(posedge clk) begin
        if (rst)
            redirects_seen <= 0;
        else if (debug_redirect)
            redirects_seen <= redirects_seen + 1;
    end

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
        clk = 0;
        rst = 1;
        run_enable = 0;
        errors = 0;
        redirects_seen = 0;

        // Program:
        // 00: ADDI x1,x0,37       ; JALR base, bit 0 intentionally set
        // 04: JAL  x5,+8          ; jump to 0x0C, x5 = 0x08
        // 08: ADDI x6,x0,99       ; wrong path, must be flushed
        // 0C: ADDI x2,x0,7
        // 10: JALR x7,0(x1)       ; target = 37 & ~1 = 36 (0x24)
        // 14: ADDI x8,x0,99       ; wrong path, must be flushed
        // 18: ADDI x9,x0,99       ; wrong path, must be flushed
        // 1C: ADDI x10,x0,99      ; wrong path, must be flushed
        // 20: NOP                 ; wrong path, must be flushed
        // 24: ADDI x3,x0,11       ; JALR destination
        // 28: NOP
        dut.if_inst.imem_inst.mem[0]  = 32'h02500093;
        dut.if_inst.imem_inst.mem[1]  = 32'h008002EF;
        dut.if_inst.imem_inst.mem[2]  = 32'h06300313;
        dut.if_inst.imem_inst.mem[3]  = 32'h00700113;
        dut.if_inst.imem_inst.mem[4]  = 32'h000083E7;
        dut.if_inst.imem_inst.mem[5]  = 32'h06300413;
        dut.if_inst.imem_inst.mem[6]  = 32'h06300493;
        dut.if_inst.imem_inst.mem[7]  = 32'h06300513;
        dut.if_inst.imem_inst.mem[8]  = 32'h00000013;
        dut.if_inst.imem_inst.mem[9]  = 32'h00B00193;
        dut.if_inst.imem_inst.mem[10] = 32'h00000013;

        repeat (2) @(posedge clk);
        #1;
        @(negedge clk);
        rst = 0;
        run_enable = 1;

        repeat (65) begin
            @(posedge clk);
            #1;
        end

        check(dut.id_inst.register_file_inst.regs[1] === 32'd37,
              "x1 contains odd JALR base address 37");
        check(dut.id_inst.register_file_inst.regs[2] === 32'd7,
              "instruction at JAL target executed");
        check(dut.id_inst.register_file_inst.regs[5] === 32'd8,
              "JAL writes PC+4 return address to x5");
        check(dut.id_inst.register_file_inst.regs[6] === 32'd0,
              "JAL wrong-path instruction did not write x6");
        check(dut.id_inst.register_file_inst.regs[7] === 32'd20,
              "JALR writes PC+4 return address to x7");
        check(dut.id_inst.register_file_inst.regs[8] === 32'd0,
              "JALR first wrong-path instruction did not write x8");
        check(dut.id_inst.register_file_inst.regs[9] === 32'd0,
              "JALR second wrong-path instruction did not write x9");
        check(dut.id_inst.register_file_inst.regs[10] === 32'd0,
              "JALR third wrong-path instruction did not write x10");
        check(dut.id_inst.register_file_inst.regs[3] === 32'd11,
              "JALR target instruction executed at aligned address 0x24");
        check(redirects_seen === 2,
              "exactly two unconditional jumps redirected the PC");
        check(!debug_memory_error,
              "no data-memory access error");
        check(!debug_illegal_instruction,
              "no illegal instruction was decoded");

        if (errors == 0) begin
            $display("TOTAL TESTS=11 ERRORS=0");
            $display("RISCV PIPELINE JUMPS: integration test passed");
        end
        else begin
            $display("TOTAL TESTS=11 ERRORS=%0d", errors);
            $display("RISCV PIPELINE JUMPS: integration test failed");
        end

        $finish;
    end
endmodule
