`timescale 1ns / 1ps

module tb_instruction_memory_write;

    reg clk;
    reg enable;
    reg [31:0] address;
    wire [31:0] instruction;
    wire valid;

    reg write_enable;
    reg [31:0] write_address;
    reg [31:0] write_data;

    integer tests;
    integer errors;

    instruction_memory #(
        .ADDR_WIDTH(8),
        .INIT_FILE("")
    ) dut (
        .clk(clk),
        .enable(enable),
        .address(address),
        .instruction(instruction),
        .valid(valid),
        .write_enable(write_enable),
        .write_address(write_address),
        .write_data(write_data)
    );

    always #5 clk = ~clk;

    task check;
        input condition;
        input [255:0] label_text;
        begin
            tests = tests + 1;
            if (condition === 1'b1)
                $display("OK: %0s", label_text);
            else begin
                $display("ERROR: %0s", label_text);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        clk = 0;
        enable = 0;
        address = 0;
        write_enable = 0;
        write_address = 0;
        write_data = 0;
        tests = 0;
        errors = 0;

        // Program word at byte address 0x10 (word index 4).
        @(negedge clk);
        write_enable = 1;
        write_address = 32'h00000010;
        write_data = 32'h02A00113; // addi x2,x0,42
        @(posedge clk);
        #1;
        check(dut.mem[4] === 32'h02A00113,
              "aligned runtime write updates selected word");

        // A write must not alter the synchronous read output/valid state.
        check(valid === 1'bx || valid === 1'b0,
              "write does not fabricate a read response");

        // Read back the written instruction.
        @(negedge clk);
        write_enable = 0;
        enable = 1;
        address = 32'h00000010;
        @(posedge clk);
        #1;
        check(instruction === 32'h02A00113 && valid === 1'b1,
              "written instruction can be read back synchronously");

        // Unaligned write must be rejected.
        @(negedge clk);
        write_enable = 1;
        write_address = 32'h00000012;
        write_data = 32'hFFFFFFFF;
        @(posedge clk);
        #1;
        check(dut.mem[4] === 32'h02A00113,
              "unaligned runtime write is rejected");

        // Out-of-range write must be rejected for 256 words (1 KiB).
        @(negedge clk);
        write_address = 32'h00000400;
        write_data = 32'hFFFFFFFF;
        @(posedge clk);
        #1;
        check(dut.mem[4] === 32'h02A00113,
              "out-of-range runtime write is rejected");

        // With write disabled, normal synchronous reads still work.
        @(negedge clk);
        write_enable = 0;
        address = 32'h00000000;
        @(posedge clk);
        #1;
        check(instruction === 32'h00000013 && valid === 1'b1,
              "normal fetch remains operational after programming");

        // Disabled read holds its previous output and valid flag.
        @(negedge clk);
        enable = 0;
        address = 32'h00000010;
        @(posedge clk);
        #1;
        check(instruction === 32'h00000013 && valid === 1'b1,
              "disabled read preserves output and valid");

        $display("");
        $display("INSTRUCTION MEMORY WRITE TESTS=%0d ERRORS=%0d", tests, errors);
        if (errors == 0)
            $display("INSTRUCTION MEMORY WRITE: PASSED");
        else
            $display("INSTRUCTION MEMORY WRITE: FAILED");
        $finish;
    end

endmodule
