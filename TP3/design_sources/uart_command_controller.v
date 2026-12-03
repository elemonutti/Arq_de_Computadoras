`timescale 1ns / 1ps

// Packet parser and response serializer between UART byte interfaces and
// the command executor. UART RX/TX physical layers remain independent.
module uart_command_controller (
    input wire clk, input wire reset,
    input wire [7:0] rx_byte, input wire rx_byte_valid,
    output reg command_valid, output reg [7:0] command_code,
    output reg [7:0] command_length, output reg [63:0] command_payload,
    input wire response_valid, input wire [7:0] response_status,
    input wire response_data_valid, input wire [31:0] response_data,
    output reg [7:0] tx_byte, output reg tx_start, input wire tx_done_tick,
    output wire busy, output reg packet_error
);
    localparam RX_SYNC     = 3'd0,
               RX_CMD      = 3'd1,
               RX_LENGTH   = 3'd2,
               RX_PAYLOAD  = 3'd3,
               RX_CHECKSUM = 3'd4,
               WAIT_REPLY  = 3'd5,
               RX_DISCARD  = 3'd6;
    localparam TX_IDLE=2'd0, TX_WAIT=2'd1, TX_NEXT=2'd2;
    reg [2:0] rx_state;
    reg [1:0] tx_state;
    reg [7:0] rx_cmd, rx_length, rx_count, rx_checksum;
    reg [63:0] rx_payload;
    reg [7:0] tx_buffer [0:8];
    reg [3:0] tx_length, tx_index;
    reg tx_pending;
    reg [8:0] discard_remaining;
    assign busy = (rx_state != RX_SYNC) || (tx_state != TX_IDLE) || tx_pending;

    function [7:0] expected_length;
      input [7:0] cmd;
      begin case(cmd)
        8'h01: expected_length=8'd8;
        8'h02: expected_length=8'd4;
        8'h03: expected_length=8'd0;
        8'h04: expected_length=8'd0;
        8'h05: expected_length=8'd1;
        8'h06: expected_length=8'd1;
        8'h07: expected_length=8'd4;
        8'h08: expected_length=8'd0;
        8'h09: expected_length=8'd0;
        default: expected_length=8'hff;
      endcase end
    endfunction

    task make_response;
      input [7:0] cmd;
      input [7:0] status;
      input data_valid;
      input [31:0] data;
      reg [7:0] csum;
      begin
        tx_buffer[0] <= 8'hA5;
        tx_buffer[1] <= cmd | 8'h80;
        tx_buffer[2] <= data_valid ? 8'd5 : 8'd1;
        tx_buffer[3] <= status;
        csum = (cmd | 8'h80) ^ (data_valid ? 8'd5 : 8'd1) ^ status;
        if (data_valid) begin
          tx_buffer[4] <= data[7:0]; tx_buffer[5] <= data[15:8];
          tx_buffer[6] <= data[23:16]; tx_buffer[7] <= data[31:24];
          csum = csum ^ data[7:0] ^ data[15:8] ^ data[23:16] ^ data[31:24];
          tx_length <= 4'd9;
          tx_buffer[8] <= csum;
        end else begin
          tx_length <= 4'd5;
          tx_buffer[4] <= csum;
        end
        tx_index <= 0;
        tx_pending <= 1'b1;
      end
    endtask

    always @(posedge clk) begin
      if (reset) begin
        rx_state<=RX_SYNC; tx_state<=TX_IDLE;
        rx_cmd<=0; rx_length<=0; rx_count<=0; rx_checksum<=0; rx_payload<=0;
        command_valid<=0; command_code<=0; command_length<=0; command_payload<=0;
        packet_error<=0; tx_byte<=0; tx_start<=0; tx_length<=0; tx_index<=0;
        tx_pending<=0;
        discard_remaining <= 0;
      end else begin
        command_valid<=0; tx_start<=0; packet_error<=0;

        if (rx_byte_valid && rx_state!=WAIT_REPLY) begin
          case(rx_state)
            RX_SYNC: if (rx_byte==8'hA5) rx_state<=RX_CMD;
            RX_CMD: begin rx_cmd<=rx_byte; rx_checksum<=rx_byte; rx_state<=RX_LENGTH; end
            RX_LENGTH: begin
              rx_length<=rx_byte; rx_checksum<=rx_checksum^rx_byte;
              rx_count<=0; rx_payload<=0;
              if (rx_byte > 8) begin
                  packet_error <= 1'b1;
                  make_response(rx_cmd, 8'h02, 1'b0, 32'b0);
                  // Discard the remaining payload bytes and its checksum.
                  discard_remaining <= {1'b0, rx_byte} + 9'd1;
                  rx_state <= RX_DISCARD;
              end else if (rx_byte==0) rx_state<=RX_CHECKSUM;
              else rx_state<=RX_PAYLOAD;
            end
            RX_PAYLOAD: begin
              rx_payload[rx_count*8 +: 8]<=rx_byte;
              rx_checksum<=rx_checksum^rx_byte;
              rx_count<=rx_count+1'b1;
              if (rx_count+1'b1>=rx_length) rx_state<=RX_CHECKSUM;
            end
            RX_CHECKSUM: begin
              if (rx_byte!=rx_checksum) begin
                packet_error<=1; make_response(rx_cmd,8'h03,0,0); rx_state<=RX_SYNC;
              end else if (expected_length(rx_cmd)==8'hff) begin
                make_response(rx_cmd,8'h01,0,0); rx_state<=RX_SYNC;
              end else if (rx_length!=expected_length(rx_cmd)) begin
                make_response(rx_cmd,8'h02,0,0); rx_state<=RX_SYNC;
              end else begin
                command_code<=rx_cmd; command_length<=rx_length;
                command_payload<=rx_payload; command_valid<=1; rx_state<=WAIT_REPLY;
              end
            end
            RX_DISCARD: begin
                if (discard_remaining <= 9'd1) begin
                    discard_remaining <= 0;
                    rx_state <= RX_SYNC;
                end
                else begin
                    discard_remaining <= discard_remaining - 1'b1;
                end
            end 
            default: rx_state<=RX_SYNC;
          endcase
        end

        if (response_valid && rx_state==WAIT_REPLY && !tx_pending && tx_state==TX_IDLE) begin
          make_response(command_code,response_status,response_data_valid,response_data);
          rx_state<=RX_SYNC;
        end

        case(tx_state)
          TX_IDLE: if(tx_pending) begin tx_byte<=tx_buffer[tx_index]; tx_start<=1; tx_state<=TX_WAIT; end
          TX_WAIT: if(tx_done_tick) begin
            if(tx_index+1'b1>=tx_length) begin tx_state<=TX_IDLE; tx_pending<=0; end
            else begin tx_index<=tx_index+1'b1; tx_state<=TX_NEXT; end
          end
          TX_NEXT: begin tx_byte<=tx_buffer[tx_index]; tx_start<=1; tx_state<=TX_WAIT; end
          default: tx_state<=TX_IDLE;
        endcase
      end
    end
endmodule
