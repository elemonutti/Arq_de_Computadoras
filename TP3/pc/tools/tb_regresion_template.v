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

__TESTS__

        $display("\nTOTAL TESTS=%0d ERRORS=%0d", tests, errors);
        if (errors == 0)
            $display("RISCV PIPELINE REGRESION: PASSED");
        else
            $display("RISCV PIPELINE REGRESION: FAILED");
        $finish;
    end

endmodule
