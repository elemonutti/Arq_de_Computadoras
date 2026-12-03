`timescale 1ns / 1ps
// Byte-addressable RV32I data memory: 256 x 32-bit words (1 KiB), little-endian.
// Synchronous read/write. Loads: LB/LH/LW/LBU/LHU. Stores: SB/SH/SW.
// Misaligned halfword/word and out-of-range accesses are rejected.
// Trap/exception handling is external.
module data_memory #(parameter ADDR_WIDTH=8) (
    input wire clk, input wire clock_enable,
    input wire mem_read, input wire mem_write,
    input wire [31:0] address, input wire [31:0] write_data,
    input wire [2:0] funct3,
    output reg [31:0] read_data, output reg read_valid, output reg access_error,

    // Independent synchronous read port for the Debug Unit.
    input wire debug_read_enable,
    input wire [31:0] debug_read_address,
    output reg [31:0] debug_read_data,
    output reg debug_read_valid,
    output reg debug_read_error
);
    localparam DEPTH = (1 << ADDR_WIDTH);
    reg [31:0] mem [0:DEPTH-1];
    integer i;
    wire in_range = (address[31:ADDR_WIDTH+2] == 0);
    wire [ADDR_WIDTH-1:0] word_index = address[ADDR_WIDTH+1:2];
    wire [31:0] selected_word = mem[word_index];
    wire debug_in_range = (debug_read_address[31:ADDR_WIDTH+2] == 0);
    wire [ADDR_WIDTH-1:0] debug_word_index = debug_read_address[ADDR_WIDTH+1:2];
    reg aligned;
    reg [31:0] load_value;

    always @(*) begin
        aligned = 1'b0;
        if (in_range) begin
            if (mem_read) begin
                case (funct3)
                    3'b000,3'b100: aligned=1'b1;
                    3'b001,3'b101: aligned=(address[0]==1'b0);
                    3'b010: aligned=(address[1:0]==2'b00);
                    default: aligned=1'b0;
                endcase
            end else if (mem_write) begin
                case (funct3)
                    3'b000: aligned=1'b1;
                    3'b001: aligned=(address[0]==1'b0);
                    3'b010: aligned=(address[1:0]==2'b00);
                    default: aligned=1'b0;
                endcase
            end
        end
    end

    always @(*) begin
        load_value=32'b0;
        case (funct3)
            3'b000: case(address[1:0])
                2'b00: load_value={{24{selected_word[7]}},selected_word[7:0]};
                2'b01: load_value={{24{selected_word[15]}},selected_word[15:8]};
                2'b10: load_value={{24{selected_word[23]}},selected_word[23:16]};
                2'b11: load_value={{24{selected_word[31]}},selected_word[31:24]};
            endcase
            3'b100: case(address[1:0])
                2'b00: load_value={24'b0,selected_word[7:0]};
                2'b01: load_value={24'b0,selected_word[15:8]};
                2'b10: load_value={24'b0,selected_word[23:16]};
                2'b11: load_value={24'b0,selected_word[31:24]};
            endcase
            3'b001: load_value = address[1] ? {{16{selected_word[31]}},selected_word[31:16]} :
                                             {{16{selected_word[15]}},selected_word[15:0]};
            3'b101: load_value = address[1] ? {16'b0,selected_word[31:16]} :
                                             {16'b0,selected_word[15:0]};
            3'b010: load_value=selected_word;
            default: load_value=32'b0;
        endcase
    end

    initial begin
        for (i=0;i<DEPTH;i=i+1) mem[i]=32'b0;
    end
    
    always @(posedge clk) begin
      if (clock_enable) begin
        // Default values when there is no memory operation.
        access_error <= 1'b0;
        read_valid <= 1'b0;
    
        if (mem_read || mem_write) begin
            access_error <= !aligned;
    
            if (aligned) begin
                if (mem_write) begin
                    case(funct3)
                        3'b000: case(address[1:0])
                            2'b00: mem[word_index][7:0] <= write_data[7:0];
                            2'b01: mem[word_index][15:8] <= write_data[7:0];
                            2'b10: mem[word_index][23:16] <= write_data[7:0];
                            2'b11: mem[word_index][31:24] <= write_data[7:0];
                        endcase
    
                        3'b001:
                            if(address[1])
                                mem[word_index][31:16] <= write_data[15:0];
                            else
                                mem[word_index][15:0] <= write_data[15:0];
    
                        3'b010:
                            mem[word_index] <= write_data;
    
                        default: begin end
                    endcase
                end
                else if (mem_read) begin
                    read_data <= load_value;
                    read_valid <= 1'b1;
                end
            end
        end
      end
    end

    // Debug reads use a separate synchronous port. They are intentionally
    // independent of clock_enable so the processor can remain paused while
    // the Debug Unit inspects memory. The top-level controller only grants
    // debug access while normal execution is disabled.
    always @(posedge clk) begin
        debug_read_valid <= 1'b0;
        debug_read_error <= 1'b0;

        if (debug_read_enable) begin
            // Debug memory access is word-oriented and byte-addressed.
            if (debug_in_range && (debug_read_address[1:0] == 2'b00)) begin
                debug_read_data <= mem[debug_word_index];
                debug_read_valid <= 1'b1;
            end
            else begin
                // Invalid debug addresses return a deterministic zero payload.
                debug_read_data <= 32'b0;
                debug_read_error <= 1'b1;
                debug_read_valid <= 1'b1;
            end
        end
    end
endmodule
