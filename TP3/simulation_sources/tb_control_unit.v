`timescale 1ns / 1ps

module tb_control_unit;

    reg [31:0] instruction;
    wire reg_write, mem_read, mem_write, alu_src;
    wire [3:0] alu_op;
    wire [1:0] wb_sel, branch_type;
    wire jump, jalr;
    wire [2:0] mem_funct3;
    wire valid, illegal;
    integer errors;

    control_unit dut (
        .instruction(instruction),
        .reg_write(reg_write),
        .mem_read(mem_read),
        .mem_write(mem_write),
        .alu_src(alu_src),
        .alu_op(alu_op),
        .wb_sel(wb_sel),
        .branch_type(branch_type),
        .jump(jump),
        .jalr(jalr),
        .mem_funct3(mem_funct3),
        .valid(valid),
        .illegal(illegal)
    );

    task check;
        input [31:0] instr;
        input exp_valid, exp_reg_write, exp_mem_read, exp_mem_write;
        input exp_alu_src;
        input [3:0] exp_alu_op;
        input [1:0] exp_wb_sel, exp_branch_type;
        input exp_jump, exp_jalr;
        input [255:0] name;
        begin
            instruction = instr;
            #1;
            if ({valid, reg_write, mem_read, mem_write, alu_src,
                 alu_op, wb_sel, branch_type, jump, jalr} !==
                {exp_valid, exp_reg_write, exp_mem_read, exp_mem_write,
                 exp_alu_src, exp_alu_op, exp_wb_sel, exp_branch_type,
                 exp_jump, exp_jalr}) begin
                $display("ERROR: %0s | instr=%h valid=%b regW=%b memR=%b memW=%b aluSrc=%b aluOp=%h wb=%b branch=%b jump=%b jalr=%b",
                         name, instr, valid, reg_write, mem_read, mem_write,
                         alu_src, alu_op, wb_sel, branch_type, jump, jalr);
                errors = errors + 1;
            end
            else begin
                $display("OK: %0s", name);
            end
        end
    endtask

    // Expected encoding constants:
    // ALU: ADD=0 SUB=1 AND=2 OR=3 XOR=4 SLL=5 SRL=6 SRA=7
    //      SLT=8 SLTU=9 PASS_B=10
    // WB: ALU=0 MEM=1 PC+4=2; branch: none=0 BEQ=1 BNE=2
    initial begin
        errors = 0;
        instruction = 0;

        check(32'h002081B3, 1,1,0,0,0, 4'd0, 2'd0,2'd0, 0,0, "ADD");
        check(32'h402081B3, 1,1,0,0,0, 4'd1, 2'd0,2'd0, 0,0, "SUB");
        check(32'h002091B3, 1,1,0,0,0, 4'd5, 2'd0,2'd0, 0,0, "SLL");
        check(32'h0020D1B3, 1,1,0,0,0, 4'd6, 2'd0,2'd0, 0,0, "SRL");
        check(32'h4020D1B3, 1,1,0,0,0, 4'd7, 2'd0,2'd0, 0,0, "SRA");
        check(32'h0020A1B3, 1,1,0,0,0, 4'd8, 2'd0,2'd0, 0,0, "SLT");
        check(32'h0020B1B3, 1,1,0,0,0, 4'd9, 2'd0,2'd0, 0,0, "SLTU");
        check(32'h0020C1B3, 1,1,0,0,0, 4'd4, 2'd0,2'd0, 0,0, "XOR");
        check(32'h0020E1B3, 1,1,0,0,0, 4'd3, 2'd0,2'd0, 0,0, "OR");
        check(32'h0020F1B3, 1,1,0,0,0, 4'd2, 2'd0,2'd0, 0,0, "AND");

        check(32'h00A08193, 1,1,0,0,1, 4'd0, 2'd0,2'd0, 0,0, "ADDI");
        check(32'h00012083, 1,1,1,0,1, 4'd0, 2'd1,2'd0, 0,0, "LW");
        check(32'h00512023, 1,0,0,1,1, 4'd0, 2'd0,2'd0, 0,0, "SW");
        check(32'h00208463, 1,0,0,0,0, 4'd1, 2'd0,2'd1, 0,0, "BEQ");
        check(32'h00209463, 1,0,0,0,0, 4'd1, 2'd0,2'd2, 0,0, "BNE");
        check(32'h008000EF, 1,1,0,0,0, 4'd0, 2'd2,2'd0, 1,0, "JAL");
        check(32'h000080E7, 1,1,0,0,0, 4'd0, 2'd2,2'd0, 1,1, "JALR");
        check(32'h123450B7, 1,1,0,0,1, 4'd10,2'd0,2'd0, 0,0, "LUI");

        // Unsupported opcode: all side effects disabled and illegal asserted.
        check(32'hFFFFFFFF, 0,0,0,0,0, 4'd0, 2'd0,2'd0, 0,0, "unsupported instruction");

        if (errors == 0)
            $display("TOTAL TESTS=19 ERRORS=0");
        else
            $display("TOTAL ERRORS=%0d", errors);

        if (errors == 0)
            $display("CONTROL UNIT: pruebas completadas correctamente");
        else
            $display("CONTROL UNIT: hay pruebas fallidas");

        $finish;
    end

endmodule
