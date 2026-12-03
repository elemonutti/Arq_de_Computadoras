`timescale 1ns/1ps

module tb_uart_command_controller;

    reg clk = 0;
    reg reset = 1;

    reg [7:0] rx_byte = 0;
    reg rx_byte_valid = 0;

    wire command_valid;
    wire [7:0] command_code;
    wire [7:0] command_length;
    wire [63:0] command_payload;

    reg response_valid = 0;
    reg [7:0] response_status = 0;
    reg response_data_valid = 0;
    reg [31:0] response_data = 0;

    wire [7:0] tx_byte;
    wire tx_start;
    reg tx_done_tick = 0;

    wire busy;
    wire packet_error;

    integer tests = 0;
    integer errors = 0;
    integer i;
    integer tx_count = 0;
    integer previous_count = 0;
    integer command_valid_count = 0;

    reg [7:0] captured [0:8];

    reg [7:0] checksum;

    uart_command_controller dut (
        .clk(clk),
        .reset(reset),

        .rx_byte(rx_byte),
        .rx_byte_valid(rx_byte_valid),

        .command_valid(command_valid),
        .command_code(command_code),
        .command_length(command_length),
        .command_payload(command_payload),

        .response_valid(response_valid),
        .response_status(response_status),
        .response_data_valid(response_data_valid),
        .response_data(response_data),

        .tx_byte(tx_byte),
        .tx_start(tx_start),
        .tx_done_tick(tx_done_tick),

        .busy(busy),
        .packet_error(packet_error)
    );

    always #5 clk = ~clk;

    // ------------------------------------------------
    // Simulated UART transmitter completion
    // ------------------------------------------------

    always @(posedge clk) begin
        if (reset) begin
            tx_done_tick <= 0;
            tx_count <= 0;
        end
        else begin
            tx_done_tick <= 0;

            if (tx_start) begin
                captured[tx_count] <= tx_byte;
                tx_count <= tx_count + 1;
                tx_done_tick <= 1;
            end
        end
    end
    
    always @(posedge clk) begin
        if (reset)
            command_valid_count <= 0;
        else if (command_valid)
            command_valid_count <= command_valid_count + 1;
    end
    
    // ------------------------------------------------
    // Send one received byte
    // ------------------------------------------------

    task send_byte;
        input [7:0] b;
        begin
            @(negedge clk);
            rx_byte = b;
            rx_byte_valid = 1;

            @(negedge clk);
            rx_byte_valid = 0;
        end
    endtask

    // ------------------------------------------------
    // Send complete request packet
    // ------------------------------------------------

    task send_packet;
        input [7:0] cmd;
        input [7:0] len;
        input [63:0] payload;

        integer j;
        reg [7:0] csum;

        begin
            csum = cmd ^ len;

            for (j = 0; j < len && j < 8; j = j + 1)
                csum = csum ^ payload[j*8 +: 8];

            send_byte(8'hA5);
            send_byte(cmd);
            send_byte(len);

            for (j = 0; j < len && j < 8; j = j + 1)
                send_byte(payload[j*8 +: 8]);

            send_byte(csum);
        end
    endtask

    // ------------------------------------------------
    // Wait for command and validate decoding
    // ------------------------------------------------

    task check_command;
        input [7:0] expected_cmd;
        input [7:0] expected_len;
        input [63:0] expected_payload;

        begin
            wait(command_valid === 1'b1);
            #1;

            tests = tests + 1;

            if ((command_code === expected_cmd) &&
                (command_length === expected_len) &&
                (command_payload === expected_payload)) begin

                $display(
                    "OK: command %h decoded correctly",
                    expected_cmd
                );

            end
            else begin

                $display(
                    "ERROR: command %h decode mismatch | code=%h len=%h payload=%h",
                    expected_cmd,
                    command_code,
                    command_length,
                    command_payload
                );

                errors = errors + 1;
            end

            // Return ACK response.
            @(negedge clk);
            response_status = 8'h00;
            response_data_valid = 0;
            response_data = 0;
            response_valid = 1;

            @(negedge clk);
            response_valid = 0;
        end
    endtask

    // ------------------------------------------------
    // Check response frame
    // ------------------------------------------------

    task check_ack;
        input [7:0] cmd;

        integer k;
        reg [7:0] expected_checksum;

        begin
            wait(tx_count == 5);
            repeat(3) @(posedge clk);
            #1;

            expected_checksum =
                (cmd | 8'h80) ^ 8'd1 ^ 8'h00;

            tests = tests + 1;

            if ((captured[0] === 8'hA5) &&
                (captured[1] === (cmd | 8'h80)) &&
                (captured[2] === 8'd1) &&
                (captured[3] === 8'h00) &&
                (captured[4] === expected_checksum)) begin

                $display(
                    "OK: command %h ACK response correct",
                    cmd
                );

            end
            else begin

                $display(
                    "ERROR: command %h ACK response incorrect",
                    cmd
                );

                errors = errors + 1;
            end

            @(negedge clk);
            tx_count = 0;
        end
    endtask
    
    task check_data_response;
        input [7:0] cmd;
        input [31:0] expected_data;
    
        reg [7:0] expected_checksum;
    
        begin
            wait(tx_count == 9);
            repeat(3) @(posedge clk);
            #1;
    
            expected_checksum =
                (cmd | 8'h80) ^ 8'd5 ^ 8'h00 ^
                expected_data[7:0] ^
                expected_data[15:8] ^
                expected_data[23:16] ^
                expected_data[31:24];
    
            tests = tests + 1;
    
            if ((captured[0] === 8'hA5) &&
                (captured[1] === (cmd | 8'h80)) &&
                (captured[2] === 8'd5) &&
                (captured[3] === 8'h00) &&
                (captured[4] === expected_data[7:0]) &&
                (captured[5] === expected_data[15:8]) &&
                (captured[6] === expected_data[23:16]) &&
                (captured[7] === expected_data[31:24]) &&
                (captured[8] === expected_checksum)) begin
    
                $display("OK: command %h data response correct", cmd);
            end
            else begin
                $display("ERROR: command %h data response incorrect", cmd);
                errors = errors + 1;
            end
    
            @(negedge clk);
            tx_count = 0;
        end
    endtask

    // ------------------------------------------------
    // Check error response
    // ------------------------------------------------

    task check_error_response;
        input [7:0] cmd;
        input [7:0] expected_status;

        integer k;
        reg [7:0] expected_checksum;

        begin
            wait(tx_count == 5);
            repeat(3) @(posedge clk);
            #1;

            expected_checksum =
                (cmd | 8'h80) ^ 8'd1 ^ expected_status;

            tests = tests + 1;

            if ((captured[0] === 8'hA5) &&
                (captured[1] === (cmd | 8'h80)) &&
                (captured[2] === 8'd1) &&
                (captured[3] === expected_status) &&
                (captured[4] === expected_checksum)) begin

                $display(
                    "OK: command %h rejected with status %h",
                    cmd,
                    expected_status
                );

            end
            else begin

                $display(
                    "ERROR: command %h error response mismatch",
                    cmd
                );

                errors = errors + 1;
            end

            @(negedge clk);
            tx_count = 0;
        end
    endtask

    // ------------------------------------------------
    // Main test sequence
    // ------------------------------------------------

    initial begin

        repeat(3) @(posedge clk);
        #1;
        reset = 0;

        // ============================================
        // TEST 1: WRITE_INSTRUCTION
        // ============================================

        $display("");
        $display("TEST 1: WRITE_INSTRUCTION");

        send_packet(
            8'h01,
            8'd8,
            64'h00500093_00000000
        );

        check_command(
            8'h01,
            8'd8,
            64'h00500093_00000000
        );

        check_ack(8'h01);

        // ============================================
        // TEST 2: SET_PROGRAM_LENGTH
        // ============================================

        $display("");
        $display("TEST 2: SET_PROGRAM_LENGTH");

        send_packet(
            8'h02,
            8'd4,
            64'h00000010
        );

        check_command(
            8'h02,
            8'd4,
            64'h00000010
        );

        check_ack(8'h02);

        // ============================================
        // TEST 3: RUN
        // ============================================

        $display("");
        $display("TEST 3: RUN");

        send_packet(8'h03, 0, 0);
        check_command(8'h03, 0, 0);
        check_ack(8'h03);

        // ============================================
        // TEST 4: STEP
        // ============================================

        $display("");
        $display("TEST 4: STEP");

        send_packet(8'h04, 0, 0);
        check_command(8'h04, 0, 0);
        check_ack(8'h04);

        // ============================================
        // TEST 5: READ_REGISTER
        // ============================================

        $display("");
        $display("TEST 5: READ_REGISTER");

        send_packet(8'h05, 1, 64'h01);
        check_command(8'h05, 1, 64'h01);
        check_ack(8'h05);

        // ============================================
        // TEST 6: READ_LATCH
        // ============================================

        $display("");
        $display("TEST 6: READ_LATCH");

        send_packet(8'h06, 1, 64'h20);
        check_command(8'h06, 1, 64'h20);
        check_ack(8'h06);

        // ============================================
        // TEST 7: READ_MEMORY
        // ============================================

        $display("");
        $display("TEST 7: READ_MEMORY");

        send_packet(8'h07, 4, 64'h00000064);
        check_command(8'h07, 4, 64'h00000064);
        check_ack(8'h07);

        // ============================================
        // TEST 8: READ_STATUS
        // ============================================

        $display("");
        $display("TEST 8: READ_STATUS");

        send_packet(8'h08, 0, 0);
        check_command(8'h08, 0, 0);
        check_ack(8'h08);

        // ============================================
        // TEST 9: RESET_CPU
        // ============================================

        $display("");
        $display("TEST 9: RESET_CPU");

        send_packet(8'h09, 0, 0);
        check_command(8'h09, 0, 0);
        check_ack(8'h09);

        // ============================================
        // TEST 10: Invalid checksum
        // ============================================

        $display("");
        $display("TEST 10: Invalid checksum");

        send_byte(8'hA5);
        send_byte(8'h05);
        send_byte(8'h01);
        send_byte(8'h01);
        send_byte(8'h00);

        check_error_response(8'h05, 8'h03);

        // ============================================
        // TEST 11: Unknown command
        // ============================================

        $display("");
        $display("TEST 11: Unknown command");

        send_packet(8'h7F, 0, 0);

        check_error_response(8'h7F, 8'h01);

        // ============================================
        // TEST 12: Invalid command length
        // ============================================

        $display("");
        $display("TEST 12: Invalid command length");

        send_packet(8'h05, 2, 64'h00000101);

        check_error_response(8'h05, 8'h02);

        // ============================================
        // TEST 13: Payload larger than 8 bytes
        // ============================================
        $display("");
        $display("TEST 13: Oversized payload");
        send_byte(8'hA5);
        send_byte(8'h01);
        send_byte(8'h09);
        // Send all nine payload bytes
        send_byte(8'h11);
        send_byte(8'h22);
        send_byte(8'h33);
        send_byte(8'h44);
        send_byte(8'h55);
        send_byte(8'h66);
        send_byte(8'h77);
        send_byte(8'h88);
        send_byte(8'h99);
        // Send checksum
        send_byte(8'h00);
        // Check INVALID_LENGTH response
        check_error_response(8'h01, 8'h02);

        // ============================================
        // TEST 14: Recovery after invalid packet
        // ============================================

        $display("");
        $display("TEST 14: Recovery after invalid packet");

        send_packet(8'h08, 0, 0);

        check_command(8'h08, 0, 0);
        check_ack(8'h08);
        
        // ============================================
        // TEST 15: READ_REGISTER with data response
        // ============================================
        
        $display("");
        $display("TEST 15: READ_REGISTER data response");
        
        send_packet(8'h05, 1, 64'h01);
        
        wait(command_valid === 1'b1);
        #1;
        
        tests = tests + 1;
        
        if (command_code == 8'h05 &&
            command_payload[7:0] == 8'h01)
            $display("OK: READ_REGISTER request decoded");
        else begin
            $display("ERROR: READ_REGISTER request incorrect");
            errors = errors + 1;
        end
        
        @(negedge clk);
        response_status = 8'h00;
        response_data_valid = 1;
        response_data = 32'd100;
        response_valid = 1;
        
        @(negedge clk);
        response_valid = 0;
        
        check_data_response(8'h05, 32'd100);
        
        @(negedge clk);
        response_data_valid = 0;
        
        // ============================================
        // TEST 16: command_valid pulse count
        // ============================================
        
        $display("");
        $display("TEST 16: Single command_valid pulse");
        
        previous_count = command_valid_count;
        
        send_packet(8'h08, 0, 0);
        
        wait(command_valid === 1'b1);
        
        repeat(5) @(posedge clk);
        #1;
        
        tests = tests + 1;
        
        if (command_valid_count == previous_count + 1)
            $display("OK: exactly one command_valid pulse");
        else begin
            $display("ERROR: command_valid pulse count incorrect");
            errors = errors + 1;
        end
        
        // Acknowledge the command
        @(negedge clk);
        response_status = 0;
        response_data_valid = 0;
        response_valid = 1;
        
        @(negedge clk);
        response_valid = 0;
        
        check_ack(8'h08);
        
        // ============================================
        // TEST 17: Complete oversized packet with SYNC
        // ============================================
        $display("");
        $display("TEST 17: Oversized packet containing SYNC");
        
        send_byte(8'hA5);
        send_byte(8'h01);
        send_byte(8'h09);
        
        // Nine payload bytes.
        // Byte 4 deliberately contains the SYNC value.
        send_byte(8'h11);
        send_byte(8'h22);
        send_byte(8'h33);
        send_byte(8'hA5);
        send_byte(8'h55);
        send_byte(8'h66);
        send_byte(8'h77);
        send_byte(8'h88);
        send_byte(8'h99);
        
        // Checksum
        send_byte(8'h00);
        
        check_error_response(8'h01, 8'h02);
        
        // ============================================
        // TEST 18: Recovery after complete oversized packet
        // ============================================
        
        $display("");
        $display("TEST 18: Recovery after complete oversized packet");
        
        send_packet(8'h08, 0, 0);
        
        check_command(8'h08, 0, 0);
        check_ack(8'h08);

        // ============================================
        // FINAL REPORT
        // ============================================

        $display("");
        $display("==========================================");
        $display("UART COMMAND CONTROLLER EXTENDED RESULTS");
        $display("==========================================");

        $display("TOTAL TESTS=%0d", tests);
        $display("ERRORS=%0d", errors);

        if (errors == 0)
            $display("UART COMMAND CONTROLLER: PASSED");
        else
            $display("UART COMMAND CONTROLLER: FAILED");

        $finish;

    end

    // Global timeout
    initial begin
        #10000000;
        $display("ERROR: testbench timeout");
        $finish;
    end

endmodule
