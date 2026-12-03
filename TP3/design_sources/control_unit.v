`timescale 1ns / 1ps

// Main decoder for the required RV32I instruction subset.
// ALU operation codes must match alu_rv32.v.
module control_unit (
    input  wire [31:0] instruction,

    output reg         reg_write,
    output reg         mem_read,
    output reg         mem_write,
    output reg         alu_src,
    output reg  [3:0]  alu_op,
    output reg  [1:0]  wb_sel,
    output reg  [1:0]  branch_type,
    output reg         jump,
    output reg         jalr,
    output reg  [2:0]  mem_funct3,
    output reg         valid,
    output reg         illegal
);

    localparam ALU_ADD    = 4'd0;
    localparam ALU_SUB    = 4'd1;
    localparam ALU_AND    = 4'd2;
    localparam ALU_OR     = 4'd3;
    localparam ALU_XOR    = 4'd4;
    localparam ALU_SLL    = 4'd5;
    localparam ALU_SRL    = 4'd6;
    localparam ALU_SRA    = 4'd7;
    localparam ALU_SLT    = 4'd8;
    localparam ALU_SLTU   = 4'd9;
    localparam ALU_PASS_B = 4'd10;

    localparam WB_ALU = 2'b00;
    localparam WB_MEM = 2'b01;
    localparam WB_PC4 = 2'b10;

    localparam BR_NONE = 2'b00;
    localparam BR_BEQ  = 2'b01;
    localparam BR_BNE  = 2'b10;

    wire [6:0] opcode = instruction[6:0];
    wire [2:0] funct3 = instruction[14:12];
    wire [6:0] funct7 = instruction[31:25];

    always @(*) begin
        // Safe defaults: unsupported encodings have no side effects.
        reg_write   = 1'b0;
        mem_read    = 1'b0;
        mem_write   = 1'b0;
        alu_src     = 1'b0;
        alu_op      = ALU_ADD;
        wb_sel      = WB_ALU;
        branch_type = BR_NONE;
        jump        = 1'b0;
        jalr        = 1'b0;
        mem_funct3  = funct3;
        valid       = 1'b0;
        illegal     = 1'b0;

        case (opcode)

            // R-type: ADD, SUB, SLL, SLT, SLTU, XOR, SRL, SRA, OR, AND
            7'b0110011: begin
                case (funct3)
                    3'b000: begin
                        if (funct7 == 7'b0000000) begin
                            alu_op = ALU_ADD;
                            valid = 1'b1;
                        end
                        else if (funct7 == 7'b0100000) begin
                            alu_op = ALU_SUB;
                            valid = 1'b1;
                        end
                    end
                    3'b001: if (funct7 == 7'b0000000) begin alu_op = ALU_SLL; valid = 1'b1; end
                    3'b010: if (funct7 == 7'b0000000) begin alu_op = ALU_SLT; valid = 1'b1; end
                    3'b011: if (funct7 == 7'b0000000) begin alu_op = ALU_SLTU; valid = 1'b1; end
                    3'b100: if (funct7 == 7'b0000000) begin alu_op = ALU_XOR; valid = 1'b1; end
                    3'b101: begin
                        if (funct7 == 7'b0000000) begin alu_op = ALU_SRL; valid = 1'b1; end
                        else if (funct7 == 7'b0100000) begin alu_op = ALU_SRA; valid = 1'b1; end
                    end
                    3'b110: if (funct7 == 7'b0000000) begin alu_op = ALU_OR; valid = 1'b1; end
                    3'b111: if (funct7 == 7'b0000000) begin alu_op = ALU_AND; valid = 1'b1; end
                    default: valid = 1'b0;
                endcase
                if (valid)
                    reg_write = 1'b1;
            end

            // I-type arithmetic/logical: ADDI, SLTI, SLTIU, XORI, ORI, ANDI,
            // SLLI, SRLI, SRAI.
            7'b0010011: begin
                alu_src = 1'b1;
                case (funct3)
                    3'b000: begin alu_op = ALU_ADD; valid = 1'b1; end
                    3'b010: begin alu_op = ALU_SLT; valid = 1'b1; end
                    3'b011: begin alu_op = ALU_SLTU; valid = 1'b1; end
                    3'b100: begin alu_op = ALU_XOR; valid = 1'b1; end
                    3'b110: begin alu_op = ALU_OR; valid = 1'b1; end
                    3'b111: begin alu_op = ALU_AND; valid = 1'b1; end
                    3'b001: begin
                        if (funct7 == 7'b0000000) begin alu_op = ALU_SLL; valid = 1'b1; end
                    end
                    3'b101: begin
                        if (funct7 == 7'b0000000) begin alu_op = ALU_SRL; valid = 1'b1; end
                        else if (funct7 == 7'b0100000) begin alu_op = ALU_SRA; valid = 1'b1; end
                    end
                    default: valid = 1'b0;
                endcase
                if (valid) begin
                    reg_write = 1'b1;
                    wb_sel = WB_ALU;
                end
                else begin
                    alu_src = 1'b0;
                end
            end

            // Loads: LB, LH, LW, LBU, LHU
            7'b0000011: begin
                case (funct3)
                    3'b000, 3'b001, 3'b010, 3'b100, 3'b101: begin
                        valid = 1'b1;
                        reg_write = 1'b1;
                        mem_read = 1'b1;
                        alu_src = 1'b1;
                        alu_op = ALU_ADD;
                        wb_sel = WB_MEM;
                    end
                    default: valid = 1'b0;
                endcase
            end

            // Stores: SB, SH, SW
            7'b0100011: begin
                case (funct3)
                    3'b000, 3'b001, 3'b010: begin
                        valid = 1'b1;
                        mem_write = 1'b1;
                        alu_src = 1'b1;
                        alu_op = ALU_ADD;
                    end
                    default: valid = 1'b0;
                endcase
            end

            // Conditional branches: BEQ and BNE
            7'b1100011: begin
                case (funct3)
                    3'b000: begin valid = 1'b1; branch_type = BR_BEQ; alu_op = ALU_SUB; end
                    3'b001: begin valid = 1'b1; branch_type = BR_BNE; alu_op = ALU_SUB; end
                    default: valid = 1'b0;
                endcase
            end

            // JAL
            7'b1101111: begin
                valid = 1'b1;
                reg_write = 1'b1;
                jump = 1'b1;
                wb_sel = WB_PC4;
            end

            // JALR (only funct3=000 is defined)
            7'b1100111: begin
                if (funct3 == 3'b000) begin
                    valid = 1'b1;
                    reg_write = 1'b1;
                    jump = 1'b1;
                    jalr = 1'b1;
                    wb_sel = WB_PC4;
                end
            end

            // Custom HALT instruction (custom-0 opcode).
            // It is recognized as legal but has no architectural side effects.
            7'b0001011: begin
                valid = 1'b1;
            end

            // LUI
            7'b0110111: begin
                valid = 1'b1;
                reg_write = 1'b1;
                alu_src = 1'b1;
                alu_op = ALU_PASS_B;
                wb_sel = WB_ALU;
            end

            default: valid = 1'b0;
        endcase

        illegal = ~valid;
    end

endmodule
