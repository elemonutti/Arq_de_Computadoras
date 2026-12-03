`timescale 1ns / 1ps

module tb_program_counter;

    reg clk;
    reg rst;
    reg enable;
    reg [31:0] next_pc;
    wire [31:0] pc;
    wire [31:0] pc_plus4;
    integer errors;

    program_counter dut (
        .clk(clk),
        .rst(rst),
        .enable(enable),
        .next_pc(next_pc),
        .pc(pc),
        .pc_plus4(pc_plus4)
    );

    always #5 clk = ~clk;

    task check;
        input [31:0] expected_pc;
        input [31:0] expected_pc4;
        input [255:0] test_name;
        begin
            #1;
            if ((pc !== expected_pc) || (pc_plus4 !== expected_pc4)) begin
                $display("ERROR: %0s | PC=%h expected=%h | PC+4=%h expected=%h",
                    test_name, pc, expected_pc, pc_plus4, expected_pc4);
                errors = errors + 1;
            end
            else begin
                $display("OK: %0s | PC=%h PC+4=%h",
                    test_name, pc, pc_plus4);
            end
        end
    endtask

    initial begin
        clk = 0;
        rst = 0;
        enable = 0;
        next_pc = 0;
        errors = 0;

        // Synchronous reset to address zero.
        @(negedge clk);
        rst = 1;
        @(posedge clk);
        check(32'h00000000, 32'h00000004, "synchronous reset to zero");
        @(negedge clk);
        rst = 0;

        // Load first sequential address.
        enable = 1;
        next_pc = 32'h00000004;
        @(posedge clk);
        check(32'h00000004, 32'h00000008, "load sequential next PC");

        // Load another sequential address.
        @(negedge clk);
        next_pc = 32'h00000008;
        @(posedge clk);
        check(32'h00000008, 32'h0000000C, "advance to next instruction");

        // Hold PC when enable is low (stall or global pause).
        @(negedge clk);
        enable = 0;
        next_pc = 32'h00000040;
        @(posedge clk);
        check(32'h00000008, 32'h0000000C, "disable holds PC");

        // Load a branch target.
        @(negedge clk);
        enable = 1;
        next_pc = 32'h00000030;
        @(posedge clk);
        check(32'h00000030, 32'h00000034, "load branch target");

        // Load a JALR target (bit zero is expected to be cleared upstream).
        @(negedge clk);
        next_pc = 32'h00000120;
        @(posedge clk);
        check(32'h00000120, 32'h00000124, "load jump target");

        // Reset has priority over enable.
        @(negedge clk);
        rst = 1;
        enable = 1;
        next_pc = 32'h00000200;
        @(posedge clk);
        check(32'h00000000, 32'h00000004, "reset priority over enable");

        if (errors == 0)
            $display("TOTAL TESTS=6 ERRORS=0");
        else
            $display("TOTAL ERRORS=%0d", errors);

        if (errors == 0)
            $display("PROGRAM COUNTER: pruebas completadas correctamente");
        else
            $display("PROGRAM COUNTER: hay pruebas fallidas");

        $finish;
    end

endmodule
