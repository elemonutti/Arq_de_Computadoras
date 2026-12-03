`timescale 1ns / 1ps

module tb_riscv_pipeline_branches;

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
        // 00: ADDI x1,x0,5
        // 04: ADDI x2,x0,5
        // 08: BEQ  x1,x2,+8   -> taken, skip 0C
        // 0C: ADDI x3,x0,99   -> must be flushed
        // 10: ADDI x3,x0,7
        // 14: BNE  x1,x2,+8   -> not taken
        // 18: ADDI x4,x0,9
        // 1C: BNE  x1,x0,+8   -> taken, skip 20
        // 20: ADDI x5,x0,99   -> must be flushed
        // 24: ADDI x5,x0,11
        // 28: NOP
        dut.if_inst.imem_inst.mem[0]  = 32'h00500093;
        dut.if_inst.imem_inst.mem[1]  = 32'h00500113;
        dut.if_inst.imem_inst.mem[2]  = 32'h00208463;
        dut.if_inst.imem_inst.mem[3]  = 32'h06300193;
        dut.if_inst.imem_inst.mem[4]  = 32'h00700193;
        dut.if_inst.imem_inst.mem[5]  = 32'h00209463;
        dut.if_inst.imem_inst.mem[6]  = 32'h00900213;
        dut.if_inst.imem_inst.mem[7]  = 32'h00009463;
        dut.if_inst.imem_inst.mem[8]  = 32'h06300293;
        dut.if_inst.imem_inst.mem[9]  = 32'h00B00293;
        dut.if_inst.imem_inst.mem[10] = 32'h00000013;

        repeat (2) @(posedge clk);
        #1;
        @(negedge clk);
        rst = 0;
        run_enable = 1;

        repeat (60) begin
            @(posedge clk);
            #1;
        end

        check(dut.id_inst.register_file_inst.regs[1] === 32'd5,
              "x1 initialized to 5");
        check(dut.id_inst.register_file_inst.regs[2] === 32'd5,
              "x2 initialized to 5");
        check(dut.id_inst.register_file_inst.regs[3] === 32'd7,
              "taken BEQ flushed wrong-path write to x3");
        check(dut.id_inst.register_file_inst.regs[4] === 32'd9,
              "not-taken BNE allowed sequential instruction");
        check(dut.id_inst.register_file_inst.regs[5] === 32'd11,
              "taken BNE flushed wrong-path write to x5");
        check(redirects_seen === 2,
              "exactly two conditional branches redirected the PC");
        check(!debug_memory_error,
              "no data-memory access error");
        check(!debug_illegal_instruction,
              "no illegal instruction was decoded");

        if (errors == 0) begin
            $display("TOTAL TESTS=8 ERRORS=0");
            $display("RISCV PIPELINE BRANCHES: integration test passed");
        end
        else begin
            $display("TOTAL TESTS=8 ERRORS=%0d", errors);
            $display("RISCV PIPELINE BRANCHES: integration test failed");
        end

        $finish;
    end

endmodule
