`timescale 1ns / 1ps

// Extended end-to-end tests for UART command execution, STEP, and Debug reads.
module tb_riscv_uart_top_extended;
    localparam integer CLK_FREQ = 1_228_800;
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
        .clk(clk), .reset(reset), .uart_rx_pin(uart_rx_pin),
        .uart_tx_pin(uart_tx_pin), .status_leds(status_leds),
        .debug_pc(debug_pc), .debug_halted(debug_halted),
        .debug_pipeline_empty(debug_pipeline_empty),
        .debug_program_done(debug_program_done), .system_busy(system_busy)
    );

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
    integer step_advance_count = 0;
    integer step_count_before = 0;

    // Count actual global pipeline advance-enable edges, not PC increments.
    always @(posedge clk) begin
        if (reset)
            step_advance_count <= 0;
        else if (dut.pipeline_inst.pipeline_advance)
            step_advance_count <= step_advance_count + 1;
    end
    reg [7:0] b0, b1, b2, b3, b4, b5, b6, b7, b8;
    reg [7:0] checksum;

    task check;
        input condition;
        input [8*120-1:0] label;
        begin
            tests = tests + 1;
            if (condition) $display("OK: %0s", label);
            else begin errors = errors + 1; $display("ERROR: %0s", label); end
        end
    endtask

    task send_uart_byte;
        input [7:0] value;
        integer bit_index;
        begin
            @(negedge clk); uart_rx_pin = 1'b0;
            repeat (BIT_CYCLES) @(negedge clk);
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                uart_rx_pin = value[bit_index];
                repeat (BIT_CYCLES) @(negedge clk);
            end
            uart_rx_pin = 1'b1;
            repeat (BIT_CYCLES) @(negedge clk);
        end
    endtask

    task send_packet;
        input [7:0] command;
        input [7:0] length;
        input [63:0] payload;
        reg [7:0] csum;
        integer byte_index;
        begin
            csum = command ^ length;
            send_uart_byte(8'hA5);
            send_uart_byte(command);
            send_uart_byte(length);
            for (byte_index = 0; byte_index < length; byte_index = byte_index + 1) begin
                send_uart_byte(payload[byte_index*8 +: 8]);
                csum = csum ^ payload[byte_index*8 +: 8];
            end
            send_uart_byte(csum);
        end
    endtask

    task receive_uart_byte;
        output [7:0] value;
        integer timeout_cycles;
        begin
            timeout_cycles = 0;
            while (!tx_byte_valid && timeout_cycles < 20000) begin
                @(posedge clk); timeout_cycles = timeout_cycles + 1;
            end
            if (timeout_cycles >= 20000) value = 8'hxx;
            else begin value = tx_byte; @(posedge clk); end
        end
    endtask

    task expect_ack;
        input [7:0] response_command;
        input [7:0] expected_status;
        reg [7:0] r0, r1, r2, r3, r4;
        begin
            receive_uart_byte(r0); receive_uart_byte(r1); receive_uart_byte(r2);
            receive_uart_byte(r3); receive_uart_byte(r4);
            check((r0 == 8'hA5) && (r1 == response_command) &&
                  (r2 == 8'd1) && (r3 == expected_status) &&
                  (r4 == (response_command ^ 8'd1 ^ expected_status)),
                  "UART ACK/status frame and checksum valid");
        end
    endtask

    task expect_data;
        input [7:0] response_command;
        input [31:0] expected_data;
        reg [7:0] r0, r1, r2, r3, r4, r5, r6, r7, r8;
        reg [7:0] csum;
        begin
            receive_uart_byte(r0); receive_uart_byte(r1); receive_uart_byte(r2);
            receive_uart_byte(r3); receive_uart_byte(r4); receive_uart_byte(r5);
            receive_uart_byte(r6); receive_uart_byte(r7); receive_uart_byte(r8);
            csum = r1 ^ r2 ^ r3 ^ r4 ^ r5 ^ r6 ^ r7;
            // Case-inequality detects X/Z values too; ordinary logical
            // inequality can itself evaluate to X and hide the diagnostic.
            if ((r0 !== 8'hA5) || (r1 !== response_command) ||
                (r2 !== 8'd5) || (r3 !== 8'h00) ||
                ({r7,r6,r5,r4} !== expected_data) || (r8 !== csum)) begin
                $display("DIAGNOSTIC: cmd=%02h len=%02h status=%02h data=0x%08h expected=0x%08h checksum_rx=%02h checksum_calc=%02h",
                         r1, r2, r3, {r7,r6,r5,r4}, expected_data, r8, csum);
            end
            check((r0 === 8'hA5) && (r1 === response_command) &&
                  (r2 === 8'd5) && (r3 === 8'h00) &&
                  ({r7,r6,r5,r4} === expected_data) && (r8 === csum),
                  "UART debug data and checksum valid");
        end
    endtask

    task write_instruction;
        input [31:0] address;
        input [31:0] instruction;
        begin
            send_packet(8'h01, 8'd8, {instruction, address});
            expect_ack(8'h81, 8'h00);
        end
    endtask

    task read_register;
        input [7:0] register_index;
        input [31:0] expected_value;
        begin
            send_packet(8'h05, 8'd1, {56'b0, register_index});
            expect_data(8'h85, expected_value);
        end
    endtask

    task read_latch;
        input [7:0] latch_index;
        input [31:0] expected_value;
        begin
            send_packet(8'h06, 8'd1, {56'b0, latch_index});
            expect_data(8'h86, expected_value);
        end
    endtask

    task read_memory;
        input [31:0] address;
        input [31:0] expected_value;
        begin
            send_packet(8'h07, 8'd4, {32'b0, address});
            expect_data(8'h87, expected_value);
        end
    endtask

    initial begin
        repeat (10) @(posedge clk);
        reset = 1'b0;
        repeat (10) @(posedge clk);

        $display("\nTEST 1: Load a program through UART");
        // Program:
        // 0x00 ADDI x1,x0,100
        // 0x04 ADDI x2,x0,42
        // 0x08 SW   x2,0(x1)
        // 0x0C LW   x3,0(x1)
        // 0x10 ADDI x4,x3,1
        // 0x14..0x38 NOP
        // 0x3C HALT
        write_instruction(32'd0,  32'h06400093);
        write_instruction(32'd4,  32'h02A00113);
        write_instruction(32'd8,  32'h0020A023);
        write_instruction(32'd12, 32'h0000A183);
        write_instruction(32'd16, 32'h00118213);
        for (i = 5; i < 15; i = i + 1)
            write_instruction(i * 4, 32'h00000013);
        write_instruction(32'd60, 32'h0000000B);

        send_packet(8'h02, 8'd4, {32'b0, 32'd64});
        expect_ack(8'h82, 8'h00);

        $display("\nTEST 2: Execute one pipeline clock per STEP command");
        step_count_before = step_advance_count;
        for (i = 0; i < 8; i = i + 1) begin
            send_packet(8'h04, 8'd0, 64'b0);
            expect_ack(8'h84, 8'h00);
        end
        $display("DIAGNOSTIC: STEP requested=8, observed pipeline_advance edges=%0d, PC=0x%08h",
                 step_advance_count - step_count_before, debug_pc);
        check((step_advance_count - step_count_before) == 8,
              "Eight STEP commands generated exactly eight pipeline advance edges");
        read_register(8'd1, 32'd100);

        $display("\nTEST 3: Resume with RUN and drain the pipeline");
        send_packet(8'h03, 8'd0, 64'b0);
        expect_ack(8'h83, 8'h00);
        wait (debug_program_done === 1'b1);
        wait (debug_pipeline_empty === 1'b1);
        check(debug_halted === 1'b1, "CPU reached HALT after STEP-to-RUN transition");
        check(debug_pipeline_empty === 1'b1, "Pipeline drained after RUN");

        $display("\nTEST 4: Read architectural registers over UART");
        read_register(8'd1, 32'd100);
        read_register(8'd2, 32'd42);
        read_register(8'd3, 32'd42);
        read_register(8'd4, 32'd43);

        $display("\nTEST 5: Read pipeline latch valid fields after drain");
        read_latch(8'd0, 32'd0);   // IF/ID valid
        read_latch(8'd32, 32'd0);  // ID/EX valid
        read_latch(8'd64, 32'd0);  // EX/MEM valid
        read_latch(8'd96, 32'd0);  // MEM/WB valid

        $display("\nTEST 6: Read Data Memory over UART");
        read_memory(32'd100, 32'd42);

        $display("\nTEST 7: Read packed processor status");
        $display("DIAGNOSTIC STATUS INPUTS: halted=%b empty=%b done=%b end_pending=%b memory_error=%b illegal=%b load_use=%b memory_wait=%b redirect=%b",
                 debug_halted, debug_pipeline_empty, debug_program_done,
                 dut.debug_program_end_pending, dut.debug_memory_error,
                 dut.debug_illegal_instruction, dut.debug_load_use_hazard,
                 dut.debug_memory_wait, dut.debug_redirect);
        send_packet(8'h08, 8'd0, 64'b0);
        expect_data(8'h88, 32'd7); // expected: halted | pipeline_empty | program_done

        $display("\nTEST 8: Reset CPU and verify reset/retention behavior");
        send_packet(8'h09, 8'd0, 64'b0);
        expect_ack(8'h89, 8'h00);
        repeat (3) @(posedge clk);
        read_register(8'd1, 32'd0);
        // Data Memory has no reset port in the current implementation.
        // The written word is expected to persist across RESET_CPU.
        read_memory(32'd100, 32'd42);

        $display("========================================");
        $display("RISCV UART EXTENDED INTEGRATION RESULTS");
        $display("TOTAL TESTS=%0d", tests);
        $display("ERRORS=%0d", errors);
        if (errors == 0) $display("RISCV UART EXTENDED INTEGRATION: PASSED");
        else $display("RISCV UART EXTENDED INTEGRATION: FAILED");
        $finish;
    end

    initial begin
        #100_000_000;
        $display("ERROR: global simulation timeout");
        $finish;
    end
endmodule
