`timescale 1ns / 1ps

// Multi-byte stream test: checks byte order and that consecutive frames
// are received without losing or duplicating bytes.
module tb_uart_multi_byte_stream;
    localparam CLK_FREQ = 100_000_000;
    localparam BAUD_RATE = 19200;
    localparam N_BYTES = 8;

    reg clk;
    reg reset;
    reg rx_pc;
    wire tx_pc;
    wire tick;
    wire rx_done;
    wire [7:0] rx_data;
    wire tx_done;
    reg tx_start;
    reg [7:0] tx_data;

    reg [7:0] expected [0:N_BYTES-1];
    integer i;
    integer tests;
    integer errors;

    baud_rate_gen #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE)) u_baud (
        .clk(clk), .reset(reset), .tick(tick)
    );

    // PC -> FPGA receiver (serial stimulus is driven by pc_send_byte).
    uart_rx #(.NB_DATA(8), .SB_TICK(16)) u_rx (
        .clk(clk), .reset(reset), .rx(rx_pc), .s_tick(tick),
        .rx_done_tick(rx_done), .dout(rx_data)
    );

    // FPGA transmitter -> PC receiver is checked by sampling tx_pc.
    uart_tx #(.NB_DATA(8), .SB_TICK(16)) u_tx (
        .clk(clk), .reset(reset), .tx_start(tx_start), .s_tick(tick),
        .din(tx_data), .tx_done_tick(tx_done), .tx(tx_pc)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // PC serial transmitter, 8N1, LSB first.
    task pc_send_byte;
        input [7:0] value;
        integer b;
        begin
            @(negedge clk);
            rx_pc = 1'b0;
            #(BIT_PERIOD);
            for (b = 0; b < 8; b = b + 1) begin
                rx_pc = value[b];
                #(BIT_PERIOD);
            end
            rx_pc = 1'b1;
            #(BIT_PERIOD);
        end
    endtask

    // PC serial receiver, 8N1, samples near the center of each bit.
    task pc_receive_byte;
        output [7:0] value;
        integer b;
        begin
            @(negedge tx_pc);
            #(BIT_PERIOD / 2);
            for (b = 0; b < 8; b = b + 1) begin
                #(BIT_PERIOD);
                value[b] = tx_pc;
            end
            #(BIT_PERIOD);
            if (tx_pc !== 1'b1) begin
                $display("ERROR: invalid UART stop bit");
                errors = errors + 1;
            end
        end
    endtask

    localparam integer BIT_PERIOD = 1_000_000_000 / BAUD_RATE;

    reg [7:0] received;

    initial begin
        rx_pc = 1'b1;
        tx_start = 1'b0;
        tx_data = 8'h00;
        reset = 1'b1;
        tests = 0;
        errors = 0;

        expected[0] = 8'hA5;
        expected[1] = 8'h01;
        expected[2] = 8'h04;
        expected[3] = 8'h00;
        expected[4] = 8'hFF;
        expected[5] = 8'h55;
        expected[6] = 8'hAA;
        expected[7] = 8'h7E;

        repeat (5) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;

        $display("TEST 1: PC to FPGA RX, ordered multi-byte stream");
        for (i = 0; i < N_BYTES; i = i + 1) begin
            fork
                pc_send_byte(expected[i]);
                begin
                    @(posedge rx_done);
                    #1;
                    tests = tests + 1;
                    if (rx_data !== expected[i]) begin
                        $display("ERROR: RX byte %0d expected=%02h got=%02h",
                                 i, expected[i], rx_data);
                        errors = errors + 1;
                    end else begin
                        $display("OK: RX byte %0d = %02h", i, rx_data);
                    end
                end
            join
        end

        $display("");
        $display("TEST 2: FPGA TX to PC, ordered multi-byte stream");
        for (i = 0; i < N_BYTES; i = i + 1) begin
            tx_data = expected[i];
            @(negedge clk);
            tx_start = 1'b1;
            @(negedge clk);
            tx_start = 1'b0;

            pc_receive_byte(received);
            tests = tests + 1;
            if (received !== expected[i]) begin
                $display("ERROR: TX byte %0d expected=%02h got=%02h",
                         i, expected[i], received);
                errors = errors + 1;
            end else begin
                $display("OK: TX byte %0d = %02h", i, received);
            end
            @(posedge tx_done);
        end

        $display("");
        $display("UART MULTI-BYTE STREAM TESTS=%0d ERRORS=%0d", tests, errors);
        if (errors == 0)
            $display("UART MULTI-BYTE STREAM: PASSED");
        else
            $display("UART MULTI-BYTE STREAM: FAILED");
        $finish;
    end

    initial begin
        #30_000_000;
        $display("ERROR: UART multi-byte stream timeout");
        $finish;
    end
endmodule
