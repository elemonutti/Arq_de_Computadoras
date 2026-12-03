`timescale 1ns / 1ps

module tb_pipeline_reg;

    reg clk;
    reg rst;
    reg advance;
    reg stall;
    reg flush;
    reg in_valid;
    reg [31:0] data_in;
    wire [31:0] data_out;
    wire out_valid;
    integer errors;

    pipeline_reg #(.DATA_WIDTH(32)) dut (
        .clk(clk),
        .rst(rst),
        .advance(advance),
        .stall(stall),
        .flush(flush),
        .in_valid(in_valid),
        .data_in(data_in),
        .data_out(data_out),
        .out_valid(out_valid)
    );

    always #5 clk = ~clk;

    task check;
        input [31:0] expected_data;
        input expected_valid;
        input [255:0] name;
        begin
            #1;
            if ((data_out !== expected_data) || (out_valid !== expected_valid)) begin
                $display("ERROR: %0s | data=%h expected=%h valid=%b expected_valid=%b",
                         name, data_out, expected_data, out_valid, expected_valid);
                errors = errors + 1;
            end
            else begin
                $display("OK: %0s", name);
            end
        end
    endtask

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    initial begin
        clk = 0;
        rst = 0;
        advance = 1;
        stall = 0;
        flush = 0;
        in_valid = 0;
        data_in = 0;
        errors = 0;

        // Synchronous reset.
        @(negedge clk);
        rst = 1;
        tick;
        check(32'h00000000, 1'b0, "reset clears data and valid");
        @(negedge clk);
        rst = 0;

        // Capture a valid instruction/data word.
        data_in = 32'h12345678;
        in_valid = 1;
        tick;
        check(32'h12345678, 1'b1, "capture valid input");

        // Stall holds both data and valid even if input changes.
        @(negedge clk);
        stall = 1;
        data_in = 32'hAAAAAAAA;
        in_valid = 1;
        tick;
        check(32'h12345678, 1'b1, "stall holds previous contents");

        // Flush has priority over stall when advance is enabled.
        @(negedge clk);
        flush = 1;
        tick;
        check(32'h00000000, 1'b0, "flush injects invalid bubble despite stall");

        // Remove flush and stall; capture another valid word.
        @(negedge clk);
        flush = 0;
        stall = 0;
        data_in = 32'hCAFEBABE;
        in_valid = 1;
        tick;
        check(32'hCAFEBABE, 1'b1, "capture after flush");

        // Capture an invalid bubble.
        @(negedge clk);
        in_valid = 0;
        data_in = 32'hFFFFFFFF;
        tick;
        check(32'hFFFFFFFF, 1'b0, "invalid input propagates invalid");

        // Global step/advance disabled: hold state.
        @(negedge clk);
        advance = 0;
        in_valid = 1;
        data_in = 32'h0BADF00D;
        tick;
        check(32'hFFFFFFFF, 1'b0, "advance disabled holds state");

        // Re-enable and capture.
        @(negedge clk);
        advance = 1;
        tick;
        check(32'h0BADF00D, 1'b1, "capture after advance re-enabled");

        if (errors == 0)
            $display("TOTAL TESTS=7 ERRORS=0");
        else
            $display("TOTAL ERRORS=%0d", errors);

        if (errors == 0)
            $display("PIPELINE REGISTER: pruebas completadas correctamente");
        else
            $display("PIPELINE REGISTER: hay pruebas fallidas");

        $finish;
    end

endmodule
