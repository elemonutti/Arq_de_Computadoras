`timescale 1ns / 1ps

module tb_register_file;

    reg clk;
    reg rst;
    reg we;
    reg [4:0] ra1, ra2, wa;
    reg [31:0] wd;
    wire [31:0] rd1, rd2;

    integer errors;
    integer i;

    register_file dut (
        .clk(clk),
        .rst(rst),
        .we(we),
        .ra1(ra1),
        .ra2(ra2),
        .wa(wa),
        .wd(wd),
        .rd1(rd1),
        .rd2(rd2)
    );

    always #5 clk = ~clk;

    task check;
        input [31:0] expected1;
        input [31:0] expected2;
        input [255:0] label;
        begin
            #1;
            if ((rd1 !== expected1) || (rd2 !== expected2)) begin
                $display("ERROR: %0s | rd1=%h expected=%h | rd2=%h expected=%h",
                         label, rd1, expected1, rd2, expected2);
                errors = errors + 1;
            end
            else begin
                $display("OK: %0s | rd1=%h rd2=%h", label, rd1, rd2);
            end
        end
    endtask

    task write_reg;
        input [4:0] address;
        input [31:0] data;
        begin
            @(negedge clk);
            we = 1'b1;
            wa = address;
            wd = data;
            @(posedge clk);
            #1;
            @(negedge clk);
            we = 1'b0;
            wa = 5'd0;
            wd = 32'd0;
        end
    endtask

    initial begin
        clk = 1'b0;
        rst = 1'b0;
        we  = 1'b0;
        ra1 = 5'd0;
        ra2 = 5'd0;
        wa  = 5'd0;
        wd  = 32'd0;
        errors = 0;

        // Reset all writable registers.
        @(negedge clk);
        rst = 1'b1;
        @(posedge clk);
        #1;
        rst = 1'b0;

        // Test reset state and x0.
        ra1 = 5'd1; ra2 = 5'd0;
        check(32'h00000000, 32'h00000000, "reset values and x0");

        // Write two registers, then read both simultaneously.
        write_reg(5'd1, 32'h12345678);
        write_reg(5'd2, 32'hA5A55A5A);
        ra1 = 5'd1; ra2 = 5'd2;
        check(32'h12345678, 32'hA5A55A5A, "two independent read ports");

        // Read the same register on both ports.
        ra1 = 5'd1; ra2 = 5'd1;
        check(32'h12345678, 32'h12345678, "same address on both read ports");

        // x0 must remain zero even if a write is attempted.
        write_reg(5'd0, 32'hFFFFFFFF);
        ra1 = 5'd0; ra2 = 5'd1;
        check(32'h00000000, 32'h12345678, "write to x0 is ignored");

        // Explicit same-cycle bypass before the active clock edge.
        @(negedge clk);
        we = 1'b1;
        wa = 5'd3;
        wd = 32'hCAFEBABE;
        ra1 = 5'd3;
        ra2 = 5'd3;
        check(32'hCAFEBABE, 32'hCAFEBABE, "same-cycle bypass on both ports");
        @(posedge clk);
        #1;
        we = 1'b0;
        wa = 5'd0;
        wd = 32'd0;
        ra1 = 5'd3;
        ra2 = 5'd1;
        check(32'hCAFEBABE, 32'h12345678, "bypass value stored after clock");

        // Reset has priority over a simultaneous write.
        @(negedge clk);
        rst = 1'b1;
        we = 1'b1;
        wa = 5'd4;
        wd = 32'hFFFFFFFF;
        @(posedge clk);
        #1;
        rst = 1'b0;
        we = 1'b0;
        wa = 5'd0;
        wd = 32'd0;
        ra1 = 5'd1;
        ra2 = 5'd4;
        check(32'h00000000, 32'h00000000, "reset clears registers and has priority");

        // Confirm all writable registers are zero after reset.
        for (i = 1; i < 32; i = i + 1) begin
            ra1 = i[4:0];
            ra2 = 5'd0;
            check(32'h00000000, 32'h00000000, "register cleared by reset");
        end

        if (errors == 0)
            $display("TOTAL ERRORS=0");
        else
            $display("TOTAL ERRORS=%0d", errors);

        if (errors == 0)
            $display("REGISTER FILE: pruebas completadas correctamente");
        else
            $display("REGISTER FILE: hay pruebas fallidas");

        $finish;
    end

endmodule

