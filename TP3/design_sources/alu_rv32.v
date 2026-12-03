`timescale 1ns / 1ps
// ALU combinacional de 32 bits para el subconjunto RV32I del TP final.
// ALU_OP es un codigo INTERNO; NO es el opcode de la instruccion RISC-V.
module alu_rv32 (
    input  wire [31:0] A,
    input  wire [31:0] B,
    input  wire [3:0]  ALU_OP,
    output reg  [31:0] RES
);
    localparam [3:0] OP_ADD  = 4'd0;
    localparam [3:0] OP_SUB  = 4'd1;
    localparam [3:0] OP_AND  = 4'd2;
    localparam [3:0] OP_OR   = 4'd3;
    localparam [3:0] OP_XOR  = 4'd4;
    localparam [3:0] OP_SLL  = 4'd5;
    localparam [3:0] OP_SRL  = 4'd6;
    localparam [3:0] OP_SRA  = 4'd7;
    localparam [3:0] OP_SLT  = 4'd8;
    localparam [3:0] OP_SLTU = 4'd9;
    localparam [3:0] OP_PASS_B = 4'd10; // LUI: pasa el inmediato U

    always @(*) begin
        case (ALU_OP)
            OP_ADD:    RES = A + B;
            OP_SUB:    RES = A - B;
            OP_AND:    RES = A & B;
            OP_OR:     RES = A | B;
            OP_XOR:    RES = A ^ B;
            OP_SLL:    RES = A << B[4:0];
            OP_SRL:    RES = A >> B[4:0];
            OP_SRA:    RES = $signed(A) >>> B[4:0];
            OP_SLT:    RES = ($signed(A) < $signed(B)) ? 32'd1 : 32'd0;
            OP_SLTU:   RES = (A < B) ? 32'd1 : 32'd0;
            OP_PASS_B: RES = B;
            default:   RES = 32'd0;
        endcase
    end
endmodule

