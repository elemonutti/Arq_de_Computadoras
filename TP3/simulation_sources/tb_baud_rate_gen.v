`timescale 1ns / 1ps

module tb_baud_rate_gen;
    localparam CLK_FREQ  = 100_000_000;
    localparam BAUD_RATE = 19200;
    localparam EXPECTED  = (CLK_FREQ + BAUD_RATE * 8) / (BAUD_RATE * 16);
    localparam N_TICKS   = 20;

    reg clk;
    reg reset;
    wire tick;

    integer cycles;
    integer measured;
    integer errors;

    baud_rate_gen #(
        .CLK_FREQ(CLK_FREQ),
        .BAUD_RATE(BAUD_RATE)
    ) dut (
        .clk(clk),
        .reset(reset),
        .tick(tick)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    initial begin
        cycles = 0;
        measured = 0;
        errors = 0;
        reset = 1'b1;

        repeat (5) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;

        while (!tick) @(posedge clk);

        while (measured < N_TICKS) begin
            @(posedge clk);
            cycles = cycles + 1;
            if (tick) begin
                measured = measured + 1;
                if (cycles != EXPECTED) begin
                    $display("ERROR: interval %0d = %0d cycles, expected %0d",
                             measured, cycles, EXPECTED);
                    errors = errors + 1;
                end else begin
                    $display("OK: baud tick interval %0d = %0d cycles",
                             measured, cycles);
                end
                cycles = 0;
            end
        end

        $display("");
        $display("BAUD RATE GEN TESTS=%0d ERRORS=%0d", N_TICKS, errors);
        if (errors == 0)
            $display("BAUD RATE GEN: PASSED");
        else
            $display("BAUD RATE GEN: FAILED");
        $finish;
    end

    initial begin
        #2_000_000;
        $display("ERROR: baud rate test timeout");
        $finish;
    end
endmodule
