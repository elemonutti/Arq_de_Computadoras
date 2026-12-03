`timescale 1ns / 1ps

module tb_id_stage;

    reg clk, rst;
    reg if_id_valid;
    reg [31:0] if_id_pc, if_id_pc4, if_id_instruction;
    reg advance, id_ex_stall, id_ex_flush;
    reg wb_reg_write;
    reg [4:0] wb_rd;
    reg [31:0] wb_data;

    wire id_ex_valid;
    wire [31:0] id_ex_pc, id_ex_pc4;
    wire [31:0] id_ex_rs1_value, id_ex_rs2_value, id_ex_immediate;
    wire [4:0] id_ex_rs1, id_ex_rs2, id_ex_rd;
    wire [2:0] id_ex_funct3;
    wire [3:0] id_ex_alu_op;
    wire [1:0] id_ex_wb_sel, id_ex_branch_type;
    wire id_ex_reg_write, id_ex_mem_read, id_ex_mem_write;
    wire id_ex_alu_src, id_ex_jump, id_ex_jalr;
    wire decode_valid, decode_illegal;

    integer errors, tests;

    id_stage dut (
        .clk(clk), .rst(rst),
        .if_id_valid(if_id_valid),
        .if_id_pc(if_id_pc), .if_id_pc4(if_id_pc4),
        .if_id_instruction(if_id_instruction),
        .advance(advance), .id_ex_stall(id_ex_stall),
        .id_ex_flush(id_ex_flush),
        .wb_reg_write(wb_reg_write), .wb_rd(wb_rd), .wb_data(wb_data),
        .id_ex_valid(id_ex_valid),
        .id_ex_pc(id_ex_pc), .id_ex_pc4(id_ex_pc4),
        .id_ex_rs1_value(id_ex_rs1_value),
        .id_ex_rs2_value(id_ex_rs2_value),
        .id_ex_immediate(id_ex_immediate),
        .id_ex_rs1(id_ex_rs1), .id_ex_rs2(id_ex_rs2),
        .id_ex_rd(id_ex_rd), .id_ex_funct3(id_ex_funct3),
        .id_ex_alu_op(id_ex_alu_op),
        .id_ex_wb_sel(id_ex_wb_sel),
        .id_ex_branch_type(id_ex_branch_type),
        .id_ex_reg_write(id_ex_reg_write),
        .id_ex_mem_read(id_ex_mem_read),
        .id_ex_mem_write(id_ex_mem_write),
        .id_ex_alu_src(id_ex_alu_src),
        .id_ex_jump(id_ex_jump), .id_ex_jalr(id_ex_jalr),
        .decode_valid(decode_valid), .decode_illegal(decode_illegal)
    );

    always #5 clk = ~clk;

    task tick;
        begin @(posedge clk); #1; end
    endtask

    task check;
        input condition;
        input [255:0] name;
        begin
            if (condition !== 1'b1) begin
                $display("ERROR: %0s", name);
                errors = errors + 1;
            end
            else $display("OK: %0s", name);
            tests = tests + 1;
        end
    endtask

    task present_instruction;
        input [31:0] instr;
        input [31:0] pc;
        begin
            @(negedge clk);
            if_id_instruction = instr;
            if_id_pc = pc;
            if_id_pc4 = pc + 4;
            if_id_valid = 1;
            tick;
        end
    endtask

    initial begin
        clk=0; rst=1;
        if_id_valid=0; if_id_pc=0; if_id_pc4=0; if_id_instruction=32'h00000013;
        advance=1; id_ex_stall=0; id_ex_flush=0;
        wb_reg_write=0; wb_rd=0; wb_data=0;
        errors=0; tests=0;

        tick;
        @(negedge clk); rst=0;

        // Initialize x1=5 and x2=10 through the WB interface.
        wb_reg_write=1; wb_rd=5'd1; wb_data=32'd5;
        tick;
        @(negedge clk); wb_rd=5'd2; wb_data=32'd10;
        tick;
        @(negedge clk); wb_reg_write=0;

        // ADD x3,x1,x2
        present_instruction(32'h002081B3,32'h00000040);
        check(id_ex_valid && id_ex_pc==32'h40 && id_ex_pc4==32'h44,
              "ADD: valid and PC fields captured");
        check(id_ex_rs1==1 && id_ex_rs2==2 && id_ex_rd==3,
              "ADD: register addresses decoded");
        check(id_ex_rs1_value==5 && id_ex_rs2_value==10,
              "ADD: register operands read correctly");
        check(id_ex_alu_op==0 && id_ex_reg_write && !id_ex_mem_read &&
              !id_ex_mem_write && !id_ex_alu_src,
              "ADD: control signals decoded");

        // ADDI x4,x1,7
        present_instruction(32'h00708213,32'h44);
        check(id_ex_valid && id_ex_rs1_value==5 &&
              id_ex_immediate==7 && id_ex_alu_src && id_ex_rd==4,
              "ADDI: source, immediate and destination decoded");

        // LW x5,0(x1)
        present_instruction(32'h0000A283,32'h48);
        check(id_ex_valid && id_ex_mem_read && id_ex_reg_write &&
              id_ex_wb_sel==2'b01 && id_ex_alu_src &&
              id_ex_immediate==0 && id_ex_rd==5,
              "LW: memory-read controls decoded");

        // SW x2,4(x1)
        present_instruction(32'h0020A223,32'h4C);
        check(id_ex_valid && id_ex_mem_write && !id_ex_reg_write &&
              id_ex_alu_src && id_ex_rs2_value==10 &&
              id_ex_immediate==4,
              "SW: store controls and operands decoded");

        // BEQ x1,x2,+8
        present_instruction(32'h00208463,32'h50);
        check(id_ex_valid && id_ex_branch_type==2'b01 &&
              id_ex_alu_op==4'd1 && id_ex_rs1_value==5 &&
              id_ex_rs2_value==10,
              "BEQ: branch type and operands decoded");

        // Unsupported instruction must become invalid and have no side effects.
        present_instruction(32'hFFFFFFFF,32'h54);
        check(!id_ex_valid && !id_ex_reg_write &&
              !id_ex_mem_read && !id_ex_mem_write,
              "unsupported instruction becomes an invalid bubble");
        check(decode_illegal, "unsupported instruction raises decode_illegal");

        // Invalid IF/ID entry must not propagate as a valid instruction.
        @(negedge clk);
        if_id_valid=0;
        if_id_instruction=32'h002081B3;
        tick;
        check(!id_ex_valid, "invalid IF/ID entry propagates as invalid");

        if (errors==0)
            $display("TOTAL TESTS=%0d ERRORS=0",tests);
        else
            $display("TOTAL TESTS=%0d ERRORS=%0d",tests,errors);
        if (errors==0) $display("ID STAGE: pruebas completadas correctamente");
        else $display("ID STAGE: hay pruebas fallidas");
        $finish;
    end
endmodule
