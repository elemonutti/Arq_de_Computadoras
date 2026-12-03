`timescale 1ns / 1ps

module tb_instruction_memory;

    reg clk;
    reg enable;
    reg [31:0] address;
    wire [31:0] instruction;
    wire valid;
    integer errors;

    instruction_memory #(
        .ADDR_WIDTH(8),
        .INIT_FILE("")
    ) dut (
        .clk(clk),
        .enable(enable),
        .address(address),
        .instruction(instruction),
        .valid(valid)
    );

    always #5 clk = ~clk;

    task check;
        input [31:0] expected_instruction;
        input expected_valid;
        input [255:0] test_name;
        begin
            #1;
            if ((instruction !== expected_instruction) || (valid !== expected_valid)) begin
                $display("ERROR: %0s | instr=%h expected=%h valid=%b expected_valid=%b",
                    test_name, instruction, expected_instruction, valid, expected_valid);
                errors = errors + 1;
            end
            else begin
                $display("OK: %0s | instruction=%h valid=%b",
                    test_name, instruction, valid);
            end
        end
    endtask

    initial begin
        clk = 0;
        enable = 0;
        address = 0;
        errors = 0;

        // Override memory contents for deterministic simulation.
        dut.mem[0] = 32'h00500093; // addi x1,x0,5
        dut.mem[1] = 32'h00A00113; // addi x2,x0,10
        dut.mem[2] = 32'h002081B3; // add x3,x1,x2
        dut.mem[3] = 32'h00000013; // nop

        // Read address 0.
        @(negedge clk);
        enable = 1;
        address = 32'h00000000;
        @(posedge clk);
        check(32'h00500093, 1'b1, "read first instruction");

        // Address is a byte address; 4 selects word index 1.
        @(negedge clk);
        address = 32'h00000004;
        @(posedge clk);
        check(32'h00A00113, 1'b1, "byte address maps to next word");

        // Read word index 2.
        @(negedge clk);
        address = 32'h00000008;
        @(posedge clk);
        check(32'h002081B3, 1'b1, "read third instruction");

        // Disable read: output and valid must hold.
        @(negedge clk);
        enable = 0;
        address = 32'h0000000C;
        @(posedge clk);
        check(32'h002081B3, 1'b1, "disabled read holds output");

        // Re-enable and read word index 3.
        @(negedge clk);
        enable = 1;
        @(posedge clk);
        check(32'h00000013, 1'b1, "read NOP instruction");

        // Unaligned address is rejected.
        @(negedge clk);
        address = 32'h00000002;
        @(posedge clk);
        check(32'h00000013, 1'b0, "unaligned address rejected");

        // Out-of-range address is rejected for 256 words (1 KiB).
        @(negedge clk);
        address = 32'h00000400;
        @(posedge clk);
        check(32'h00000013, 1'b0, "out-of-range address rejected");

        if (errors == 0)
            $display("TOTAL TESTS=7 ERRORS=0");
        else
            $display("TOTAL ERRORS=%0d", errors);

        if (errors == 0)
            $display("INSTRUCTION MEMORY: pruebas completadas correctamente");
        else
            $display("INSTRUCTION MEMORY: hay pruebas fallidas");

        $finish;
    end

endmodule
