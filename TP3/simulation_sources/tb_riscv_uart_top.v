`timescale 1ns / 1ps

module tb_riscv_uart_top;
    // Use an accelerated UART clock ratio in simulation. The synthesizable
    // top-level defaults remain 100 MHz / 19200 baud for the Basys 3.
    localparam integer CLK_FREQ = 1_228_800; // 4 clocks per 16x oversample tick
    localparam integer BAUD_RATE = 19_200;
    localparam integer BIT_CYCLES = 64;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg reset = 1'b1;
    reg uart_rx_pin = 1'b1;
    wire uart_tx_pin;
    wire [15:0] status_leds;
    wire [31:0] debug_pc;
    wire debug_halted;
    wire debug_pipeline_empty;
    wire debug_program_done;
    wire system_busy;

    riscv_uart_top #(
        .CLK_FREQ(CLK_FREQ),
        .BAUD_RATE(BAUD_RATE),
        .IMEM_ADDR_WIDTH(8),
        .DMEM_ADDR_WIDTH(8),
        .IMEM_INIT_FILE("")
    ) dut (
        .clk(clk),
        .reset(reset),
        .uart_rx_pin(uart_rx_pin),
        .uart_tx_pin(uart_tx_pin),
        .status_leds(status_leds),
        .debug_pc(debug_pc),
        .debug_halted(debug_halted),
        .debug_pipeline_empty(debug_pipeline_empty),
        .debug_program_done(debug_program_done),
        .system_busy(system_busy)
    );

    // Independent UART receiver used only to observe the DUT TX pin.
    wire uart_tick;
    baud_rate_gen #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE)) monitor_baud (
        .clk(clk), .reset(reset), .tick(uart_tick)
    );
    wire tx_byte_valid;
    wire [7:0] tx_byte;
    uart_rx monitor_rx (
        .clk(clk), .reset(reset), .rx(uart_tx_pin), .s_tick(uart_tick),
        .rx_done_tick(tx_byte_valid), .dout(tx_byte)
    );

    integer tests = 0;
    integer errors = 0;
    integer i;
    reg [7:0] received;

    task check;
        input condition;
        input [8*100-1:0] label;
        begin
            tests = tests + 1;
            if (condition) $display("OK: %0s", label);
            else begin
                errors = errors + 1;
                $display("ERROR: %0s", label);
            end
        end
    endtask

    task send_uart_byte;
        input [7:0] value;
        integer bit_index;
        begin
            @(negedge clk);
            uart_rx_pin = 1'b0; // start
            repeat (BIT_CYCLES) @(negedge clk);
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                uart_rx_pin = value[bit_index];
                repeat (BIT_CYCLES) @(negedge clk);
            end
            uart_rx_pin = 1'b1; // stop
            repeat (BIT_CYCLES) @(negedge clk);
        end
    endtask

    task send_packet_no_data;
        input [7:0] command;
        input [7:0] length;
        input [63:0] payload;
        reg [7:0] checksum;
        integer byte_index;
        begin
            checksum = command ^ length;
            send_uart_byte(8'hA5);
            send_uart_byte(command);
            send_uart_byte(length);
            for (byte_index = 0; byte_index < length; byte_index = byte_index + 1) begin
                send_uart_byte(payload[byte_index*8 +: 8]);
                checksum = checksum ^ payload[byte_index*8 +: 8];
            end
            send_uart_byte(checksum);
        end
    endtask

    task receive_uart_byte;
        output [7:0] value;
        integer timeout_cycles;
        begin
            timeout_cycles = 0;
            while (!tx_byte_valid && timeout_cycles < 20000) begin
                @(posedge clk);
                timeout_cycles = timeout_cycles + 1;
            end
            if (timeout_cycles >= 20000) begin
                value = 8'hxx;
            end else begin
                value = tx_byte;
                @(posedge clk);
            end
        end
    endtask

    task expect_ack;
        input [7:0] response_command;
        reg [7:0] b0, b1, b2, b3, b4;
        begin
            receive_uart_byte(b0);
            receive_uart_byte(b1);
            receive_uart_byte(b2);
            receive_uart_byte(b3);
            receive_uart_byte(b4);
            check((b0 == 8'hA5) && (b1 == response_command) &&
                  (b2 == 8'd1) && (b3 == 8'h00) &&
                  (b4 == (response_command ^ 8'd1 ^ 8'h00)),
                  "UART ACK frame received and checksum valid");
        end
    endtask

    task expect_data_response;
        input [7:0] response_command;
        input [31:0] expected_data;
        reg [7:0] b0, b1, b2, b3, b4, b5, b6, b7, b8;
        reg [7:0] checksum;
        begin
            receive_uart_byte(b0); receive_uart_byte(b1); receive_uart_byte(b2);
            receive_uart_byte(b3); receive_uart_byte(b4); receive_uart_byte(b5);
            receive_uart_byte(b6); receive_uart_byte(b7); receive_uart_byte(b8);
            checksum = b1 ^ b2 ^ b3 ^ b4 ^ b5 ^ b6 ^ b7;
            check((b0 == 8'hA5) && (b1 == response_command) &&
                  (b2 == 8'd5) && (b3 == 8'h00) &&
                  ({b7,b6,b5,b4} == expected_data) && (b8 == checksum),
                  "UART data response and checksum valid");
        end
    endtask

    initial begin
        repeat (10) @(posedge clk);
        reset = 1'b0;
        repeat (10) @(posedge clk);

        // ADDI x1, x0, 5 at byte address 0: 0x00500093.
        send_packet_no_data(8'h01, 8'd8,
            {32'h00500093, 32'h00000000});
        expect_ack(8'h81);

        // HALT at byte address 4: 0x0000000B.
        send_packet_no_data(8'h01, 8'd8,
            {32'h0000000B, 32'h00000004});
        expect_ack(8'h81);

        // Program length = 8 bytes.
        send_packet_no_data(8'h02, 8'd4,
            {32'h00000000, 32'h00000008});
        expect_ack(8'h82);

        // Run program and wait for the pipeline to drain.
        send_packet_no_data(8'h03, 8'd0, 64'b0);
        expect_ack(8'h83);
        wait (debug_program_done === 1'b1);
        wait (debug_pipeline_empty === 1'b1);
        check(debug_halted === 1'b1, "CPU reached HALT through UART-loaded program");
        check(debug_pipeline_empty === 1'b1, "Pipeline drained after UART-triggered RUN");

        // Read x1; the expected architectural result is 5.
        send_packet_no_data(8'h05, 8'd1, {56'b0, 8'd1});
        expect_data_response(8'h85, 32'd5);

        $display("========================================");
        $display("RISCV UART TOP INTEGRATION RESULTS");
        $display("TOTAL TESTS=%0d", tests);
        $display("ERRORS=%0d", errors);
        if (errors == 0) $display("RISCV UART TOP INTEGRATION: PASSED");
        else $display("RISCV UART TOP INTEGRATION: FAILED");
        $finish;
    end

    initial begin
        #20_000_000;
        $display("ERROR: global simulation timeout");
        $finish;
    end
endmodule
