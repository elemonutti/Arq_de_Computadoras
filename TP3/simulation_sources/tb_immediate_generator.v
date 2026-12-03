`timescale 1ns / 1ps

module tb_immediate_generator;

    reg  [31:0] instruction;
    wire [31:0] immediate;
    integer errors;

    immediate_generator dut (
        .instruction(instruction),
        .immediate(immediate)
    );

    task check;
        input [31:0] instr;
        input [31:0] expected;
        input [255:0] test_name;
        begin
            instruction = instr;
            #1;
            if (immediate !== expected) begin
                $display("ERROR: %0s | instruction=%h immediate=%h expected=%h",
                         test_name, instruction, immediate, expected);
                errors = errors + 1;
            end
            else begin
                $display("OK: %0s | immediate=%h", test_name, immediate);
            end
        end
    endtask

    initial begin
        errors = 0;
        instruction = 32'b0;

        // I-type: +5 and -1.
        check(32'h00510093, 32'h00000005, "I-type positive immediate");
        check(32'hFFF10093, 32'hFFFFFFFF, "I-type negative immediate");

        // S-type: +12 and -4.
        // sw x5, 12(x2): imm[11:5]=0, imm[4:0]=01100.
        check(32'h00512623, 32'h0000000C, "S-type positive immediate");
        // S immediate -4: imm[11:5]=1111111, imm[4:0]=11100.
        check(32'hFE512E23, 32'hFFFFFFFC, "S-type negative immediate");

        // B-type: +16 and -16.
        // beq x0,x0,+16
        check(32'h00000863, 32'h00000010, "B-type positive immediate");
        // beq x0,x0,-16
        check(32'hFE0008E3, 32'hFFFFFFF0, "B-type negative immediate");

        // U-type: LUI x1, 0x12345
        check(32'h123450B7, 32'h12345000, "U-type immediate");

        // J-type: +8 and -8.
        // jal x0,+8
        check(32'h0080006F, 32'h00000008, "J-type positive immediate");
        // jal x0,-8
        check(32'hFF9FF06F, 32'hFFFFFFF8, "J-type negative immediate");

        // R-type and unsupported opcode must return zero.
        check(32'h002081B3, 32'h00000000, "R-type has no immediate");
        check(32'h00000000, 32'h00000000, "unsupported opcode returns zero");

        if (errors == 0)
            $display("TOTAL TESTS=11 ERRORS=0");
        else
            $display("TOTAL ERRORS=%0d", errors);

        if (errors == 0)
            $display("IMMEDIATE GENERATOR: pruebas completadas correctamente");
        else
            $display("IMMEDIATE GENERATOR: hay pruebas fallidas");

        $finish;
    end

endmodule

