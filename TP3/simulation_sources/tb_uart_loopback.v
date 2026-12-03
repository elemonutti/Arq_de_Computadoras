`timescale 1ns / 1ps

module tb_uart_loopback;
    localparam NB_DATA = 8;
    localparam N_RANDOM_BYTES = 10;
    localparam CLK_FREQ = 100_000_000;
    localparam BAUD_RATE = 19200;

    reg clk;
    reg reset;
    reg tx_start;
    reg [NB_DATA-1:0] tx_data;
    wire tick;
    wire serial_line;
    wire tx_done;
    wire rx_done;
    wire [NB_DATA-1:0] rx_data;

    integer i;
    integer tests;
    integer errors;

    baud_rate_gen #(
        .CLK_FREQ(CLK_FREQ),
        .BAUD_RATE(BAUD_RATE)
    ) u_baud (
        .clk(clk), .reset(reset), .tick(tick)
    );

    uart_tx #(.NB_DATA(NB_DATA), .SB_TICK(16)) u_tx (
        .clk(clk), .reset(reset), .tx_start(tx_start),
        .s_tick(tick), .din(tx_data),
        .tx_done_tick(tx_done), .tx(serial_line)
    );

    uart_rx #(.NB_DATA(NB_DATA), .SB_TICK(16)) u_rx (
        .clk(clk), .reset(reset), .rx(serial_line),
        .s_tick(tick), .rx_done_tick(rx_done), .dout(rx_data)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    task send_and_check;
        input [7:0] value;
        begin
            @(negedge clk);
            tx_data = value;
            tx_start = 1'b1;
            @(negedge clk);
            tx_start = 1'b0;

            @(posedge rx_done);
            #1;
            tests = tests + 1;
            if (rx_data !== value) begin
                $display("ERROR: sent=%02h received=%02h", value, rx_data);
                errors = errors + 1;
            end else begin
                $display("OK: sent=%02h received=%02h", value, rx_data);
            end
            @(posedge tx_done);
            @(negedge clk);
        end
    endtask

    initial begin
        tx_start = 1'b0;
        tx_data = 8'h00;
        reset = 1'b1;
        tests = 0;
        errors = 0;

        repeat (5) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;

        send_and_check(8'h00);
        send_and_check(8'hFF);
        send_and_check(8'h55);
        send_and_check(8'hAA);
        send_and_check(8'hA5);
        send_and_check(8'h01);
        send_and_check(8'h80);
        send_and_check(8'h7E);

        for (i = 0; i < N_RANDOM_BYTES; i = i + 1)
            send_and_check($random);

        $display("");
        $display("UART LOOPBACK TESTS=%0d ERRORS=%0d", tests, errors);
        if (errors == 0)
            $display("UART LOOPBACK: PASSED");
        else
            $display("UART LOOPBACK: FAILED");
        $finish;
    end

    initial begin
        #20_000_000;
        $display("ERROR: UART loopback timeout");
        $finish;
    end
endmodule
