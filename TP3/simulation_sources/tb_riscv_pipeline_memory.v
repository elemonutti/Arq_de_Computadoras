`timescale 1ns / 1ps

module tb_riscv_pipeline_memory;

    reg clk, rst, run_enable;

    wire [31:0] debug_pc, debug_if_instruction, debug_wb_data;
    wire debug_if_valid, debug_id_valid, debug_ex_valid, debug_mem_valid;
    wire debug_wb_valid, debug_wb_reg_write;
    wire [4:0] debug_wb_rd;
    wire debug_load_use_hazard, debug_memory_wait, debug_redirect;
    wire debug_memory_error, debug_illegal_instruction;

    integer errors;
    reg saw_load_use;
    reg saw_memory_wait;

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

    // Record that both control conditions really occurred during execution.
    always @(posedge clk) begin
        if (rst) begin
            saw_load_use <= 1'b0;
            saw_memory_wait <= 1'b0;
        end
        else begin
            if (debug_load_use_hazard)
                saw_load_use <= 1'b1;
            if (debug_memory_wait)
                saw_memory_wait <= 1'b1;
        end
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
        clk = 1'b0;
        rst = 1'b1;
        run_enable = 1'b0;
        errors = 0;
        saw_load_use = 1'b0;
        saw_memory_wait = 1'b0;

        // Program:
        // 0x00: ADDI x1, x0, 100  ; base address
        // 0x04: ADDI x2, x0, 42   ; value to store
        // 0x08: SW   x2, 0(x1)    ; Mem[100] = 42
        // 0x0C: LW   x3, 0(x1)    ; x3 = Mem[100]
        // 0x10: ADDI x4, x3, 1    ; immediate load-use dependency
        // 0x14: NOP
        dut.if_inst.imem_inst.mem[0] = 32'h06400093;
        dut.if_inst.imem_inst.mem[1] = 32'h02A00113;
        dut.if_inst.imem_inst.mem[2] = 32'h0020A023;
        dut.if_inst.imem_inst.mem[3] = 32'h0000A183;
        dut.if_inst.imem_inst.mem[4] = 32'h00118213;
        dut.if_inst.imem_inst.mem[5] = 32'h00000013;

        repeat (2) @(posedge clk);
        #1;
        @(negedge clk);
        rst = 1'b0;
        run_enable = 1'b1;

        // Allow the complete sequence and memory response to retire.
        repeat (45) begin
            @(posedge clk);
            #1;
        end

        check(dut.id_inst.register_file_inst.regs[1] === 32'd100,
              "x1 contains base address 100");
        check(dut.id_inst.register_file_inst.regs[2] === 32'd42,
              "x2 contains store value 42");
        check(dut.mem_inst.data_mem_inst.mem[25] === 32'd42,
              "SW stored 42 at byte address 100");
        check(dut.id_inst.register_file_inst.regs[3] === 32'd42,
              "LW loaded 42 into x3");
        check(dut.id_inst.register_file_inst.regs[4] === 32'd43,
              "dependent ADDI used loaded value and produced 43");
        check(saw_load_use,
              "load-use hazard was detected during execution");
        check(saw_memory_wait,
              "synchronous data-memory wait occurred");
        check(!debug_memory_error,
              "no data-memory access error");

        if (errors == 0) begin
            $display("TOTAL TESTS=8 ERRORS=0");
            $display("RISCV PIPELINE MEMORY: integration test passed");
        end
        else begin
            $display("TOTAL TESTS=8 ERRORS=%0d", errors);
            $display("RISCV PIPELINE MEMORY: integration test failed");
        end

        $finish;
    end

endmodule
