`timescale 1ns / 1ps
module tb_alu_rv32;
    reg [31:0] A, B;
    reg [3:0] ALU_OP;
    wire [31:0] RES;
    integer total, errores;
    alu_rv32 dut (.A(A), .B(B), .ALU_OP(ALU_OP), .RES(RES));

    task verificar;
        input [31:0] a_in, b_in;
        input [3:0] op_in;
        input [31:0] esperado;
        begin
            A = a_in; B = b_in; ALU_OP = op_in;
            #10;
            total = total + 1;
            if (RES !== esperado) begin
                errores = errores + 1;
                $display("ERROR #%0d: OP=%0d A=%h B=%h RES=%h esperado=%h",
                         total, op_in, a_in, b_in, RES, esperado);
            end else begin
                $display("OK #%0d: OP=%0d RES=%h", total, op_in, RES);
            end
        end
    endtask

    initial begin
        total = 0; errores = 0;
        A = 0; B = 0; ALU_OP = 0;
        verificar(32'd10, 32'd20, 4'd0, 32'd30); // ADD
        verificar(32'd10, 32'd20, 4'd1, 32'hfffffff6); // SUB
        verificar(32'hffff0000, 32'h0f0f0f0f, 4'd2, 32'h0f0f0000); // AND
        verificar(32'hf0000000, 32'h0000000f, 4'd3, 32'hf000000f); // OR
        verificar(32'hff00ff00, 32'h0f0f0f0f, 4'd4, 32'hf00ff00f); // XOR
        verificar(32'd1, 32'd31, 4'd5, 32'h80000000); // SLL
        verificar(32'h80000000, 32'd31, 4'd6, 32'd1); // SRL
        verificar(32'h80000000, 32'd31, 4'd7, 32'hffffffff); // SRA
        verificar(32'hffffffff, 32'd1, 4'd8, 32'd1); // SLT signed: -1 < 1
        verificar(32'hffffffff, 32'd1, 4'd9, 32'd0); // SLTU unsigned
        verificar(32'd0, 32'h12345000, 4'd10, 32'h12345000); // PASS_B LUI
        verificar(32'hffffffff, 32'd1, 4'd0, 32'd0); // overflow modulo 2^32
        verificar(32'd1, 32'd32, 4'd5, 32'd1); // shift usa B[4:0]
        verificar(32'd1, 32'd33, 4'd5, 32'd2);
        verificar(32'h80000000, 32'd1, 4'd8, 32'd1);
        verificar(32'h80000000, 32'd1, 4'd9, 32'd0);
        verificar(32'd42, 32'd0, 4'd15, 32'd0); // operacion invalida
        $display("TOTAL=%0d ERRORES=%0d", total, errores);
        if (errores != 0) $fatal(1, "Testbench ALU: fallos detectados");
        else $display("ALU: pruebas completadas correctamente");
        $finish;
    end
endmodule
