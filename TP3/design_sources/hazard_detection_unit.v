`timescale 1ns / 1ps

// Load-use Hazard Detection Unit for the five-stage RV32I pipeline.
// Holds PC and IF/ID, and flushes ID/EX to inject one bubble when
// an instruction in ID/EX is a load whose rd is needed by IF/ID.
//
// This module detects only the classic load-use data hazard.
// Branch/jump control-hazard flushing is handled by the datapath control logic.
module hazard_detection_unit (
    input  wire        if_id_valid,
    input  wire [31:0] if_id_instruction,

    input  wire        id_ex_valid,
    input  wire        id_ex_mem_read,
    input  wire [4:0]  id_ex_rd,

    output reg         pc_stall,
    output reg         if_id_stall,
    output reg         id_ex_flush
);

    wire [6:0] opcode;
    wire [4:0] if_id_rs1;
    wire [4:0] if_id_rs2;
    reg uses_rs1;
    reg uses_rs2;
    reg load_use_hazard;

    assign opcode    = if_id_instruction[6:0];
    assign if_id_rs1 = if_id_instruction[19:15];
    assign if_id_rs2 = if_id_instruction[24:20];

    // Identify which source operands are actually read by the instruction
    // currently in IF/ID. This avoids treating immediate bits as rs2.
    always @(*) begin
        uses_rs1 = 1'b0;
        uses_rs2 = 1'b0;

        case (opcode)
            7'b0110011: begin // R-type arithmetic/logical
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end
            7'b0010011: begin // I-type arithmetic/immediate
                uses_rs1 = 1'b1;
            end
            7'b0000011: begin // Loads
                uses_rs1 = 1'b1;
            end
            7'b0100011: begin // Stores
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end
            7'b1100011: begin // Conditional branches
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end
            7'b1100111: begin // JALR
                uses_rs1 = 1'b1;
            end
            default: begin
                uses_rs1 = 1'b0;
                uses_rs2 = 1'b0;
            end
        endcase
    end

    always @(*) begin
        load_use_hazard = 1'b0;

        if (if_id_valid && id_ex_valid && id_ex_mem_read && (id_ex_rd != 5'd0)) begin
            if ((uses_rs1 && (if_id_rs1 == id_ex_rd)) ||
                (uses_rs2 && (if_id_rs2 == id_ex_rd))) begin
                load_use_hazard = 1'b1;
            end
        end

        // Default: pipeline advances normally.
        pc_stall   = 1'b0;
        if_id_stall = 1'b0;
        id_ex_flush = 1'b0;

        if (load_use_hazard) begin
            pc_stall    = 1'b1;
            if_id_stall = 1'b1;
            id_ex_flush = 1'b1;
        end
    end

endmodule
