`timescale 1ns / 1ps

// RV32I immediate generator.
// Selects the immediate format from the instruction opcode.
// Supported formats: I, S, B, U and J.
// R-type and unsupported opcodes produce zero.
module immediate_generator (
    input  wire [31:0] instruction,
    output reg  [31:0] immediate
);

    wire [6:0] opcode;
    assign opcode = instruction[6:0];

    always @(*) begin
        immediate = 32'b0;

        case (opcode)
            // I-type: loads, OP-IMM and JALR
            7'b0000011,
            7'b0010011,
            7'b1100111: begin
                immediate = {{20{instruction[31]}}, instruction[31:20]};
            end

            // S-type: stores
            7'b0100011: begin
                immediate = {{20{instruction[31]}},
                             instruction[31:25],
                             instruction[11:7]};
            end

            // B-type: conditional branches (offset is in multiples of 2 bytes)
            7'b1100011: begin
                immediate = {{19{instruction[31]}},
                             instruction[31],
                             instruction[7],
                             instruction[30:25],
                             instruction[11:8],
                             1'b0};
            end

            // U-type: LUI (AUIPC encoding is also structurally U-type,
            // although AUIPC is not part of the required instruction subset).
            7'b0110111: begin
                immediate = {instruction[31:12], 12'b0};
            end

            // J-type: JAL (offset is in multiples of 2 bytes)
            7'b1101111: begin
                immediate = {{11{instruction[31]}},
                             instruction[31],
                             instruction[19:12],
                             instruction[20],
                             instruction[30:21],
                             1'b0};
            end

            // R-type and unsupported instructions do not use an immediate.
            default: begin
                immediate = 32'b0;
            end
        endcase
    end

endmodule

