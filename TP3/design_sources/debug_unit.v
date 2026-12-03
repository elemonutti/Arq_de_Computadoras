`timescale 1ns / 1ps

// Read-only processor inspection unit.
// Request types: 00 = architectural register, 01 = pipeline latch field,
//                10 = Data Memory word (synchronous read).
// Requests are accepted only while the processor is paused.
module debug_unit (
    input  wire        clk,
    input  wire        rst,
    input  wire        access_allowed,

    input  wire        request_valid,
    input  wire [1:0]  request_type,
    input  wire [31:0] request_index,
    output wire        request_ready,

    output wire [4:0]  register_address,
    input  wire [31:0] register_data,

    output wire [1:0]  latch_bank,
    output wire [4:0]  latch_field,
    input  wire [31:0] latch_data,
    input  wire        latch_field_valid,

    output wire        memory_read_enable,
    output wire [31:0] memory_read_address,
    input  wire [31:0] memory_read_data,
    input  wire        memory_read_valid,
    input  wire        memory_read_error,

    output reg         response_valid,
    output reg  [31:0] response_data,
    output reg         response_error,
    output wire        busy
);

    localparam TYPE_REGISTER = 2'b00;
    localparam TYPE_LATCH    = 2'b01;
    localparam TYPE_MEMORY   = 2'b10;

    localparam STATE_IDLE = 1'b0;
    localparam STATE_WAIT_MEMORY = 1'b1;

    reg state;
    reg [31:0] saved_request_address;

    assign request_ready = (state == STATE_IDLE) && access_allowed && !rst;
    assign busy = (state == STATE_WAIT_MEMORY);

    assign register_address = request_index[4:0];
    assign latch_bank = request_index[6:5];
    assign latch_field = request_index[4:0];

    assign memory_read_enable = request_ready && request_valid &&
                                (request_type == TYPE_MEMORY);
    assign memory_read_address = request_index;

    always @(posedge clk) begin
        if (rst) begin
            state <= STATE_IDLE;
            saved_request_address <= 32'b0;
            response_valid <= 1'b0;
            response_data <= 32'b0;
            response_error <= 1'b0;
        end
        else begin
            response_valid <= 1'b0;
            response_error <= 1'b0;

            case (state)
                STATE_IDLE: begin
                    if (request_valid && request_ready) begin
                        case (request_type)
                            TYPE_REGISTER: begin
                                response_data <= register_data;
                                response_valid <= 1'b1;
                                response_error <= 1'b0;
                            end

                            TYPE_LATCH: begin
                                response_data <= latch_data;
                                response_valid <= 1'b1;
                                response_error <= !latch_field_valid;
                            end

                            TYPE_MEMORY: begin
                                saved_request_address <= request_index;
                                state <= STATE_WAIT_MEMORY;
                            end

                            default: begin
                                response_data <= 32'b0;
                                response_valid <= 1'b1;
                                response_error <= 1'b1;
                            end
                        endcase
                    end
                end

                STATE_WAIT_MEMORY: begin
                    if (memory_read_valid) begin
                        response_data <= memory_read_data;
                        response_valid <= 1'b1;
                        response_error <= memory_read_error;
                        state <= STATE_IDLE;
                    end
                end

                default: begin
                    state <= STATE_IDLE;
                end
            endcase
        end
    end

endmodule
