`timescale 1ns / 1ps

// Regresion de los problemas encontrados con el modelo ciclo a ciclo:
//   T1  la ultima instruccion se ejecutaba dos veces al terminar por longitud   (P1)
//   T2  un bucle al final del programa terminaba en la primera vuelta            (P2)
//   T3  una funcion ubicada al final cortaba el programa antes del HALT          (P2)
//   T4  productor -> load -> consumidor: el consumidor perdia el forwarding      (P4)
//   T5  control: salto al final como ultima instruccion. Pasa en el original y
//       con P1..P4; falla si se aplica P2 sin P3.
// Con el hardware original fallan T1..T4; con los parches P1..P4 pasan todos.
// Valores esperados generados con el simulador de referencia (iss.py).
module tb_riscv_pipeline_regresion;

    reg clk, rst, run_enable;
    reg program_length_valid;
    reg [31:0] program_length_bytes;

    wire debug_halted, debug_program_done, debug_pipeline_empty;
    integer errors, tests, i;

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
        .imem_write_enable(1'b0),
        .imem_write_address(32'b0),
        .imem_write_data(32'b0),
        .debug_request_valid(1'b0),
        .debug_request_type(2'b00),
        .debug_request_index(32'b0),
        .debug_request_ready(),
        .debug_response_valid(),
        .debug_response_data(),
        .debug_response_error(),
        .debug_busy(),
        .debug_pc(),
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
        .debug_memory_error(),
        .debug_illegal_instruction(),
        .debug_halted(debug_halted),
        .debug_pipeline_empty(debug_pipeline_empty),
        .debug_program_done(debug_program_done),
        .debug_program_end_pending()
    );

    always #5 clk = ~clk;

    task check;
        input condition;
        input [399:0] message;
        begin
            tests = tests + 1;
            if (condition !== 1'b1) begin
                $display("ERROR: %0s", message);
                errors = errors + 1;
            end
            else
                $display("OK: %0s", message);
        end
    endtask

    // Memoria de instrucciones en NOP y memoria de datos en cero.
    task clear_program;
        begin
            run_enable = 1'b0;
            program_length_valid = 1'b0;
            for (i = 0; i < 256; i = i + 1) begin
                dut.if_inst.imem_inst.mem[i] = 32'h00000013;
                dut.mem_inst.data_mem_inst.mem[i] = 32'h00000000;
            end
        end
    endtask

    // Reset, longitud del programa y ejecucion continua hasta HALT o fin.
    task run_program;
        input [31:0] length_bytes;
        integer cycle;
        begin
            @(negedge clk);
            rst = 1'b1;
            @(negedge clk);
            @(negedge clk);
            rst = 1'b0;
            program_length_bytes = length_bytes;
            program_length_valid = 1'b1;
            run_enable = 1'b1;
            for (cycle = 0; cycle < 500 && !(debug_halted || debug_program_done); cycle = cycle + 1) begin
                @(posedge clk);
                #1;
            end
            run_enable = 1'b0;
            check(debug_halted || debug_program_done, "el programa termino");
            check(debug_pipeline_empty, "el pipeline quedo vacio");
        end
    endtask

    initial begin
        clk = 1'b0;
        rst = 1'b1;
        run_enable = 1'b0;
        program_length_valid = 1'b0;
        program_length_bytes = 32'd0;
        errors = 0;
        tests = 0;

        // T1 ultima instruccion acumulativa, fin por longitud (P1)
        $display("\nT1 ultima instruccion acumulativa, fin por longitud (P1)");
        clear_program();
        dut.if_inst.imem_inst.mem[0] = 32'h00A00093;  // addi x1, x0, 10
        dut.if_inst.imem_inst.mem[1] = 32'h01400113;  // addi x2, x0, 20
        dut.if_inst.imem_inst.mem[2] = 32'h002081B3;  // add x3, x1, x2
        dut.if_inst.imem_inst.mem[3] = 32'h00108093;  // addi x1, x1, 1
        dut.if_inst.imem_inst.mem[4] = 32'h06300313;  // instruccion vieja: NO debe ejecutarse
        run_program(32'd16);
        check(dut.id_inst.register_file_inst.regs[1] === 32'h0000000B, "x1 = 0x0000000B");
        check(dut.id_inst.register_file_inst.regs[2] === 32'h00000014, "x2 = 0x00000014");
        check(dut.id_inst.register_file_inst.regs[3] === 32'h0000001E, "x3 = 0x0000001E");
        check(dut.id_inst.register_file_inst.regs[6] === 32'h00000000, "x6 = 0x00000000");

        // T2 bucle al final del programa, fin por longitud (P2)
        $display("\nT2 bucle al final del programa, fin por longitud (P2)");
        clear_program();
        dut.if_inst.imem_inst.mem[0] = 32'h00300093;  // addi x1, x0, 3
        dut.if_inst.imem_inst.mem[1] = 32'h00A10113;  // addi x2, x2, 10
        dut.if_inst.imem_inst.mem[2] = 32'hFFF08093;  // addi x1, x1, -1
        dut.if_inst.imem_inst.mem[3] = 32'hFE009CE3;  // bne x1, x0, -8
        dut.if_inst.imem_inst.mem[4] = 32'h06300313;  // instruccion vieja: NO debe ejecutarse
        run_program(32'd16);
        check(dut.id_inst.register_file_inst.regs[1] === 32'h00000000, "x1 = 0x00000000");
        check(dut.id_inst.register_file_inst.regs[2] === 32'h0000001E, "x2 = 0x0000001E");
        check(dut.id_inst.register_file_inst.regs[6] === 32'h00000000, "x6 = 0x00000000");

        // T3 funcion ubicada despues de HALT, con longitud configurada (P2)
        $display("\nT3 funcion ubicada despues de HALT, con longitud configurada (P2)");
        clear_program();
        dut.if_inst.imem_inst.mem[0] = 32'h00A00293;  // addi x5, x0, 10
        dut.if_inst.imem_inst.mem[1] = 32'h00000113;  // addi x2, x0, 0
        dut.if_inst.imem_inst.mem[2] = 32'h00510133;  // add x2, x2, x5
        dut.if_inst.imem_inst.mem[3] = 32'hFFF28293;  // addi x5, x5, -1
        dut.if_inst.imem_inst.mem[4] = 32'hFE029CE3;  // bne x5, x0, -8
        dut.if_inst.imem_inst.mem[5] = 32'h00000463;  // beq x0, x0, +8
        dut.if_inst.imem_inst.mem[6] = 32'h06300213;  // addi x4, x0, 99
        dut.if_inst.imem_inst.mem[7] = 32'h00010513;  // addi x10, x2, 0
        dut.if_inst.imem_inst.mem[8] = 32'h010000EF;  // jal x1, +16
        dut.if_inst.imem_inst.mem[9] = 32'h00050193;  // addi x3, x10, 0
        dut.if_inst.imem_inst.mem[10] = 32'h00302823;  // sw x3, 16(x0)
        dut.if_inst.imem_inst.mem[11] = 32'h0000000B;  // halt
        dut.if_inst.imem_inst.mem[12] = 32'h00A50533;  // add x10, x10, x10
        dut.if_inst.imem_inst.mem[13] = 32'h00008067;  // jalr x0, 0(x1)
        dut.if_inst.imem_inst.mem[14] = 32'h06300313;  // instruccion vieja: NO debe ejecutarse
        run_program(32'd56);
        check(dut.id_inst.register_file_inst.regs[2] === 32'h00000037, "x2 = 0x00000037");
        check(dut.id_inst.register_file_inst.regs[3] === 32'h0000006E, "x3 = 0x0000006E");
        check(dut.id_inst.register_file_inst.regs[4] === 32'h00000000, "x4 = 0x00000000");
        check(dut.id_inst.register_file_inst.regs[10] === 32'h0000006E, "x10 = 0x0000006E");
        check(dut.mem_inst.data_mem_inst.mem[4] === 32'h0000006E, "MEM[0x010] = 0x0000006E");

        // T4 productor -> load -> consumidor (P4)
        $display("\nT4 productor -> load -> consumidor (P4)");
        clear_program();
        dut.if_inst.imem_inst.mem[0] = 32'h00300493;  // addi x9, x0, 3
        dut.if_inst.imem_inst.mem[1] = 32'h00C02283;  // lw x5, 12(x0)
        dut.if_inst.imem_inst.mem[2] = 32'hFFF48493;  // addi x9, x9, -1
        dut.if_inst.imem_inst.mem[3] = 32'h0000000B;  // halt
        dut.if_inst.imem_inst.mem[4] = 32'h06300313;  // instruccion vieja: NO debe ejecutarse
        run_program(32'd16);
        check(dut.id_inst.register_file_inst.regs[5] === 32'h00000000, "x5 = 0x00000000");
        check(dut.id_inst.register_file_inst.regs[9] === 32'h00000002, "x9 = 0x00000002");

        // T5 salto al final del programa como ultima instruccion (control de P2+P3)
        $display("\nT5 salto al final del programa como ultima instruccion (control de P2+P3)");
        clear_program();
        dut.if_inst.imem_inst.mem[0] = 32'h00100293;  // addi x5, x0, 1
        dut.if_inst.imem_inst.mem[1] = 32'h00528263;  // beq x5, x5, +4
        dut.if_inst.imem_inst.mem[2] = 32'h06300313;  // instruccion vieja: NO debe ejecutarse
        run_program(32'd8);
        check(dut.id_inst.register_file_inst.regs[5] === 32'h00000001, "x5 = 0x00000001");
        check(dut.id_inst.register_file_inst.regs[6] === 32'h00000000, "x6 = 0x00000000");

        $display("\nTOTAL TESTS=%0d ERRORS=%0d", tests, errors);
        if (errors == 0)
            $display("RISCV PIPELINE REGRESION: PASSED");
        else
            $display("RISCV PIPELINE REGRESION: FAILED");
        $finish;
    end

endmodule
