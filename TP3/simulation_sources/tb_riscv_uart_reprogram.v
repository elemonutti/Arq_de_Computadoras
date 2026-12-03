`timescale 1ns / 1ps

// End-to-end UART reprogramming test:
// 1) Load and execute Program A (includes a store and instructions at 0x10).
// 2) RESET_CPU and verify architectural reset plus IMEM/DMEM retention.
// 3) Load a shorter Program B without HALT and verify automatic end-of-program.
// 4) Verify stale Program A instructions beyond Program B's length do not execute.
module tb_riscv_uart_reprogram;
    localparam integer CLK_FREQ  = 1_228_800;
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

    wire uart_tick;
    baud_rate_gen #(
        .CLK_FREQ(CLK_FREQ),
        .BAUD_RATE(BAUD_RATE)
    ) monitor_baud (
        .clk(clk), .reset(reset), .tick(uart_tick)
    );

    wire tx_byte_valid;
    wire [7:0] tx_byte;
    uart_rx monitor_rx (
        .clk(clk),
        .reset(reset),
        .rx(uart_tx_pin),
        .s_tick(uart_tick),
        .rx_done_tick(tx_byte_valid),
        .dout(tx_byte)
    );

    integer tests = 0;
    integer errors = 0;
    integer i;

    task check;
        input condition;
        input [8*120-1:0] label;
        begin
            tests = tests + 1;
            if (condition)
                $display("OK: %0s", label);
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
            uart_rx_pin = 1'b0;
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
                @(posedge clk);
                timeout_cycles = timeout_cycles + 1;
            end
            if (timeout_cycles >= 20000)
                value = 8'hxx;
            else begin
                value = tx_byte;
                @(posedge clk);
            end
        end
    endtask

    task expect_ack;
        input [7:0] response_command;
        input [7:0] expected_status;
        reg [7:0] r0, r1, r2, r3, r4;
        begin
            receive_uart_byte(r0);
            receive_uart_byte(r1);
            receive_uart_byte(r2);
            receive_uart_byte(r3);
            receive_uart_byte(r4);
            check((r0 === 8'hA5) &&
                  (r1 === response_command) &&
                  (r2 === 8'd1) &&
                  (r3 === expected_status) &&
                  (r4 === (response_command ^ 8'd1 ^ expected_status)),
                  "UART ACK and checksum valid");
        end
    endtask

    task expect_data;
        input [7:0] response_command;
        input [31:0] expected_data;
        reg [7:0] r0, r1, r2, r3, r4, r5, r6, r7, r8;
        reg [7:0] csum;
        begin
            receive_uart_byte(r0);
            receive_uart_byte(r1);
            receive_uart_byte(r2);
            receive_uart_byte(r3);
            receive_uart_byte(r4);
            receive_uart_byte(r5);
            receive_uart_byte(r6);
            receive_uart_byte(r7);
            receive_uart_byte(r8);
            csum = r1 ^ r2 ^ r3 ^ r4 ^ r5 ^ r6 ^ r7;
            if ((r0 !== 8'hA5) || (r1 !== response_command) ||
                (r2 !== 8'd5) || (r3 !== 8'h00) ||
                ({r7,r6,r5,r4} !== expected_data) || (r8 !== csum)) begin
                $display("DIAGNOSTIC DATA: cmd=%02h status=%02h data=%08h expected=%08h checksum=%02h calculated=%02h",
                         r1, r3, {r7,r6,r5,r4}, expected_data, r8, csum);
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

    task set_program_length;
        input [31:0] length_bytes;
        begin
            send_packet(8'h02, 8'd4, {32'b0, length_bytes});
            expect_ack(8'h82, 8'h00);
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

    task read_memory;
        input [31:0] address;
        input [31:0] expected_value;
        begin
            send_packet(8'h07, 8'd4, {32'b0, address});
            expect_data(8'h87, expected_value);
        end
    endtask

    task run_and_wait;
        input expected_halted;
        integer timeout_cycles;
        begin
            send_packet(8'h03, 8'd0, 64'b0);
            expect_ack(8'h83, 8'h00);

            timeout_cycles = 0;
            while ((debug_program_done !== 1'b1) && timeout_cycles < 50000) begin
                @(posedge clk);
                timeout_cycles = timeout_cycles + 1;
            end
            check(debug_program_done === 1'b1,
                  "Program completed before timeout");

            timeout_cycles = 0;
            while ((debug_pipeline_empty !== 1'b1) && timeout_cycles < 1000) begin
                @(posedge clk);
                timeout_cycles = timeout_cycles + 1;
            end
            check(debug_pipeline_empty === 1'b1,
                  "Pipeline drained after program completion");
            check(debug_halted === expected_halted,
                  "HALT state matches program type");
        end
    endtask

    initial begin
        repeat (10) @(posedge clk);
        reset = 1'b0;
        repeat (10) @(posedge clk);

        $display("\nTEST 1: Load and execute Program A");
        // Program A (24 bytes):
        // 00: ADDI x1,x0,100
        // 04: ADDI x2,x0,42
        // 08: SW   x2,0(x1)       ; DMEM[100] = 42
        // 0C: ADDI x5,x0,99       ; stale-program marker A
        // 10: ADDI x6,x0,77       ; stale instruction beyond Program B length
        // 14: HALT
        write_instruction(32'd0,  32'h06400093);
        write_instruction(32'd4,  32'h02A00113);
        write_instruction(32'd8,  32'h0020A023);
        write_instruction(32'd12, 32'h06300293);
        write_instruction(32'd16, 32'h04D00313);
        write_instruction(32'd20, 32'h0000000B);
        set_program_length(32'd24);
        run_and_wait(1'b1);

        read_register(8'd1, 32'd100);
        read_register(8'd2, 32'd42);
        read_register(8'd5, 32'd99);
        read_register(8'd6, 32'd77);
        read_memory(32'd100, 32'd42);

        $display("\nTEST 2: RESET_CPU before reprogramming");
        send_packet(8'h09, 8'd0, 64'b0);
        expect_ack(8'h89, 8'h00);
        repeat (3) @(posedge clk);

        check(debug_pc === 32'd0, "RESET_CPU returned PC to zero");
        check(debug_pipeline_empty === 1'b1, "RESET_CPU left pipeline empty");
        check(debug_halted === 1'b0, "RESET_CPU cleared halted state");
        check(debug_program_done === 1'b0, "RESET_CPU cleared program_done");
        check(dut.program_length_valid === 1'b0,
              "RESET_CPU invalidated previous program length");

        read_register(8'd1, 32'd0);
        read_register(8'd2, 32'd0);
        read_register(8'd5, 32'd0);
        read_register(8'd6, 32'd0);
        read_memory(32'd100, 32'd42);

        // Directly inspect the old instruction at byte address 16 to prove
        // RESET_CPU did not erase Instruction Memory.
        check(dut.pipeline_inst.if_inst.imem_inst.mem[4] === 32'h04D00313,
              "Instruction Memory retained Program A contents across RESET_CPU");

        $display("\nTEST 3: Load a shorter, different Program B over UART");
        // Program B (16 bytes), deliberately has NO HALT:
        // 00: ADDI x1,x0,7
        // 04: ADDI x2,x0,8
        // 08: ADD  x3,x1,x2
        // 0C: ADDI x4,x0,1
        // At 0x10 the old Program A instruction (ADDI x6,x0,77) remains in
        // IMEM, but Program B's configured length must prevent its execution.
        write_instruction(32'd0,  32'h00700093);
        write_instruction(32'd4,  32'h00800113);
        write_instruction(32'd8,  32'h002081B3);
        write_instruction(32'd12, 32'h00100213);
        set_program_length(32'd16);

        run_and_wait(1'b0);

        $display("\nTEST 4: Verify Program B results and absence of stale execution");
        read_register(8'd1, 32'd7);
        read_register(8'd2, 32'd8);
        read_register(8'd3, 32'd15);
        read_register(8'd4, 32'd1);
        read_register(8'd5, 32'd0);
        read_register(8'd6, 32'd0);
        read_memory(32'd100, 32'd42);

        check(dut.pipeline_inst.if_inst.imem_inst.mem[4] === 32'h04D00313,
              "Old instruction remains stored beyond Program B length");
        check(debug_halted === 1'b0 && debug_program_done === 1'b1 &&
              debug_pipeline_empty === 1'b1,
              "Program B ended by configured length without HALT");

        $display("\nTEST 5: Verify READ_STATUS after Program B");
        // bit0 halted=0, bit1 empty=1, bit2 program_done=1 => 0x00000006.
        send_packet(8'h08, 8'd0, 64'b0);
        expect_data(8'h88, 32'd6);

        $display("========================================");
        $display("RISCV UART REPROGRAMMING RESULTS");
        $display("TOTAL TESTS=%0d", tests);
        $display("ERRORS=%0d", errors);
        if (errors == 0)
            $display("RISCV UART REPROGRAMMING: PASSED");
        else
            $display("RISCV UART REPROGRAMMING: FAILED");
        $finish;
    end

    initial begin
        #100_000_000;
        $display("ERROR: global simulation timeout");
        $finish;
    end
endmodule
