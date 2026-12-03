`timescale 1ns / 1ps

module tb_riscv_pipeline;
    reg clk, rst, run_enable;

    wire [31:0] debug_pc, debug_if_instruction, debug_wb_data;
    wire debug_if_valid, debug_id_valid, debug_ex_valid, debug_mem_valid;
    wire debug_wb_valid, debug_wb_reg_write;
    wire [4:0] debug_wb_rd;
    wire debug_load_use_hazard, debug_memory_wait, debug_redirect;
    wire debug_memory_error, debug_illegal_instruction;

    integer errors, cycles;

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

    always #5 clk=~clk;

    initial begin
        clk=0; rst=1; run_enable=0;
        errors=0; cycles=0;

        // Program:
        // 0x00: addi x1,x0,5
        // 0x04: addi x2,x0,7
        // 0x08: add  x3,x1,x2
        // 0x0C: addi x4,x3,1
        // 0x10: nop
        dut.if_inst.imem_inst.mem[0] = 32'h00500093;
        dut.if_inst.imem_inst.mem[1] = 32'h00700113;
        dut.if_inst.imem_inst.mem[2] = 32'h002081B3;
        dut.if_inst.imem_inst.mem[3] = 32'h00118213;
        dut.if_inst.imem_inst.mem[4] = 32'h00000013;

        repeat(2) @(posedge clk);
        #1;
        @(negedge clk); rst=0; run_enable=1;

        repeat(35) begin
            @(posedge clk); #1;
            cycles=cycles+1;
        end

        // Check architectural state via Register File hierarchy.
        if (dut.id_inst.register_file_inst.regs[1] !== 32'd5) begin
            $display("ERROR: x1 expected 5, got %h",
                     dut.id_inst.register_file_inst.regs[1]);
            errors=errors+1;
        end else $display("OK: x1 = 5");

        if (dut.id_inst.register_file_inst.regs[2] !== 32'd7) begin
            $display("ERROR: x2 expected 7, got %h",
                     dut.id_inst.register_file_inst.regs[2]);
            errors=errors+1;
        end else $display("OK: x2 = 7");

        if (dut.id_inst.register_file_inst.regs[3] !== 32'd12) begin
            $display("ERROR: x3 = 12 from forwarded ADD");
            $display("      got %h",dut.id_inst.register_file_inst.regs[3]);
            errors=errors+1;
        end else $display("OK: x3 = 12 (forwarded ADD)");

        if (dut.id_inst.register_file_inst.regs[4] !== 32'd13) begin
            $display("ERROR: x4 = 13 from dependent ADDI");
            $display("      got %h",dut.id_inst.register_file_inst.regs[4]);
            errors=errors+1;
        end else $display("OK: x4 = 13 (dependent ADDI)");

        if (debug_memory_error) begin
            $display("ERROR: unexpected data memory access error");
            errors=errors+1;
        end else $display("OK: no data memory access error");

        if (errors==0)
            $display("TOTAL TESTS=5 ERRORS=0");
        else
            $display("TOTAL TESTS=5 ERRORS=%0d",errors);

        if (errors==0)
            $display("RISCV PIPELINE: integration smoke test passed");
        else
            $display("RISCV PIPELINE: integration smoke test failed");

        $finish;
    end
endmodule
