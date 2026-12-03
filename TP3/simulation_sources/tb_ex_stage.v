`timescale 1ns / 1ps

module tb_ex_stage;

    reg clk, rst;
    reg id_ex_valid;
    reg [31:0] id_ex_pc, id_ex_pc4;
    reg [31:0] id_ex_rs1_value, id_ex_rs2_value, id_ex_immediate;
    reg [4:0] id_ex_rs1, id_ex_rs2, id_ex_rd;
    reg [2:0] id_ex_funct3;
    reg [3:0] id_ex_alu_op;
    reg [1:0] id_ex_wb_sel, id_ex_branch_type;
    reg id_ex_reg_write, id_ex_mem_read, id_ex_mem_write;
    reg id_ex_alu_src, id_ex_jump, id_ex_jalr;

    reg [4:0] ex_mem_rd, mem_wb_rd;
    reg ex_mem_reg_write, ex_mem_mem_read, mem_wb_reg_write;
    reg [31:0] ex_mem_alu_result, mem_wb_writeback_data;

    reg advance, ex_mem_stall, ex_mem_flush;

    wire redirect_valid, branch_taken;
    wire [31:0] redirect_target;
    wire [1:0] forward_a, forward_b;
    wire ex_mem_valid;
    wire [31:0] ex_mem_pc4_out, ex_mem_alu_result_out, ex_mem_store_data_out;
    wire [4:0] ex_mem_rd_out;
    wire [2:0] ex_mem_funct3_out;
    wire [1:0] ex_mem_wb_sel_out;
    wire ex_mem_reg_write_out, ex_mem_mem_read_out, ex_mem_mem_write_out;

    integer errors, tests;

    ex_stage dut (
        .clk(clk), .rst(rst),
        .id_ex_valid(id_ex_valid),
        .id_ex_pc(id_ex_pc), .id_ex_pc4(id_ex_pc4),
        .id_ex_rs1_value(id_ex_rs1_value),
        .id_ex_rs2_value(id_ex_rs2_value),
        .id_ex_immediate(id_ex_immediate),
        .id_ex_rs1(id_ex_rs1), .id_ex_rs2(id_ex_rs2),
        .id_ex_rd(id_ex_rd), .id_ex_funct3(id_ex_funct3),
        .id_ex_alu_op(id_ex_alu_op), .id_ex_wb_sel(id_ex_wb_sel),
        .id_ex_branch_type(id_ex_branch_type),
        .id_ex_reg_write(id_ex_reg_write),
        .id_ex_mem_read(id_ex_mem_read), .id_ex_mem_write(id_ex_mem_write),
        .id_ex_alu_src(id_ex_alu_src), .id_ex_jump(id_ex_jump),
        .id_ex_jalr(id_ex_jalr),
        .ex_mem_rd(ex_mem_rd), .ex_mem_reg_write(ex_mem_reg_write),
        .ex_mem_mem_read(ex_mem_mem_read),
        .ex_mem_alu_result(ex_mem_alu_result),
        .mem_wb_rd(mem_wb_rd), .mem_wb_reg_write(mem_wb_reg_write),
        .mem_wb_writeback_data(mem_wb_writeback_data),
        .advance(advance), .ex_mem_stall(ex_mem_stall),
        .ex_mem_flush(ex_mem_flush),
        .redirect_valid(redirect_valid), .redirect_target(redirect_target),
        .branch_taken(branch_taken), .forward_a(forward_a), .forward_b(forward_b),
        .ex_mem_valid(ex_mem_valid), .ex_mem_pc4_out(ex_mem_pc4_out),
        .ex_mem_alu_result_out(ex_mem_alu_result_out),
        .ex_mem_store_data_out(ex_mem_store_data_out),
        .ex_mem_rd_out(ex_mem_rd_out), .ex_mem_funct3_out(ex_mem_funct3_out),
        .ex_mem_wb_sel_out(ex_mem_wb_sel_out),
        .ex_mem_reg_write_out(ex_mem_reg_write_out),
        .ex_mem_mem_read_out(ex_mem_mem_read_out),
        .ex_mem_mem_write_out(ex_mem_mem_write_out)
    );

    always #5 clk = ~clk;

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

    task tick;
        begin @(posedge clk); #1; end
    endtask

    initial begin
        clk=0; rst=1;
        id_ex_valid=0; id_ex_pc=0; id_ex_pc4=4;
        id_ex_rs1_value=0; id_ex_rs2_value=0; id_ex_immediate=0;
        id_ex_rs1=0; id_ex_rs2=0; id_ex_rd=0; id_ex_funct3=0;
        id_ex_alu_op=0; id_ex_wb_sel=0; id_ex_branch_type=0;
        id_ex_reg_write=0; id_ex_mem_read=0; id_ex_mem_write=0;
        id_ex_alu_src=0; id_ex_jump=0; id_ex_jalr=0;
        ex_mem_rd=0; ex_mem_reg_write=0; ex_mem_mem_read=0; ex_mem_alu_result=0;
        mem_wb_rd=0; mem_wb_reg_write=0; mem_wb_writeback_data=0;
        advance=1; ex_mem_stall=0; ex_mem_flush=0;
        errors=0; tests=0;

        tick;
        @(negedge clk); rst=0;

        // ADD x3,x1,x2 => 5+10=15
        id_ex_valid=1; id_ex_pc=32'h40; id_ex_pc4=32'h44;
        id_ex_rs1=1; id_ex_rs2=2; id_ex_rd=3;
        id_ex_rs1_value=5; id_ex_rs2_value=10;
        id_ex_alu_op=0; id_ex_alu_src=0; id_ex_reg_write=1;
        tick;
        check(ex_mem_valid && ex_mem_alu_result_out==15,
              "ADD operands reach ALU and EX/MEM");
        check(ex_mem_rd_out==3 && ex_mem_reg_write_out && ex_mem_pc4_out==32'h44,
              "EX/MEM captures destination, write control and PC+4");

        // ADDI x4,x1,7 => 5+7=12
        @(negedge clk);
        id_ex_rs1_value=5; id_ex_immediate=7; id_ex_alu_src=1;
        id_ex_rd=4; id_ex_alu_op=0;
        tick;
        check(ex_mem_alu_result_out==12 && ex_mem_rd_out==4,
              "ADDI selects immediate as ALU operand B");

        // EX/MEM forwarding has priority and updates operand A.
        @(negedge clk);
        id_ex_rs1=5; id_ex_rs2=2; id_ex_rs1_value=1; id_ex_rs2_value=10;
        ex_mem_rd=5; ex_mem_reg_write=1; ex_mem_mem_read=0;
        ex_mem_alu_result=20; id_ex_alu_src=0; id_ex_alu_op=0;
        tick;
        check(forward_a==2'b10 && ex_mem_alu_result_out==30,
              "EX/MEM forwarding supplies newest operand");

        // MEM/WB forwarding supplies operand B.
        @(negedge clk);
        ex_mem_reg_write=0;
        id_ex_rs1=1; id_ex_rs2=6; id_ex_rs1_value=5; id_ex_rs2_value=2;
        mem_wb_rd=6; mem_wb_reg_write=1; mem_wb_writeback_data=9;
        tick;
        check(forward_b==2'b01 && ex_mem_alu_result_out==14,
              "MEM/WB forwarding supplies operand B");

        // Store data must use forwarded rs2 even though ALU B is immediate.
        @(negedge clk);
        id_ex_rs1=1; id_ex_rs2=7; id_ex_rs1_value=100;
        id_ex_rs2_value=3; id_ex_immediate=4; id_ex_alu_src=1;
        id_ex_mem_write=1; id_ex_reg_write=0; id_ex_rd=0;
        mem_wb_rd=7; mem_wb_reg_write=1; mem_wb_writeback_data=32'h12345678;
        tick;
        check(ex_mem_alu_result_out==104 &&
              ex_mem_store_data_out==32'h12345678 && ex_mem_mem_write_out,
              "store uses forwarded rs2 while ALU calculates address");

        // BEQ taken: PC + immediate.
        @(negedge clk);
        id_ex_mem_write=0; id_ex_branch_type=2'b01;
        id_ex_rs1_value=22; id_ex_rs2_value=22;
        id_ex_pc=32'h100; id_ex_immediate=32'h10;
        id_ex_alu_src=0; id_ex_jump=0; id_ex_jalr=0;
        mem_wb_reg_write=0;
        #1;
        check(branch_taken && redirect_valid && redirect_target==32'h110,
              "BEQ taken redirects to PC plus immediate");

        // BNE not taken when operands equal.
        @(negedge clk);
        id_ex_branch_type=2'b10;
        #1;
        check(!branch_taken && !redirect_valid,
              "BNE not taken when operands are equal");

        // JAL always redirects to PC + immediate.
        @(negedge clk);
        id_ex_branch_type=0; id_ex_jump=1; id_ex_jalr=0;
        id_ex_pc=32'h200; id_ex_immediate=32'h24;
        #1;
        check(redirect_valid && redirect_target==32'h224,
              "JAL redirects to PC plus immediate");

        // JALR redirects to (rs1 + immediate) with bit 0 cleared.
        @(negedge clk);
        id_ex_jalr=1; id_ex_rs1_value=32'h301; id_ex_immediate=8;
        #1;
        check(redirect_valid && redirect_target==32'h308,
              "JALR clears least significant target bit");

        // Flush EX/MEM: output becomes invalid.
        @(negedge clk);
        id_ex_valid=1; id_ex_jump=0; id_ex_jalr=0;
        ex_mem_flush=1;
        tick;
        check(!ex_mem_valid, "EX/MEM flush inserts invalid bubble");

        if (errors==0) $display("TOTAL TESTS=%0d ERRORS=0",tests);
        else $display("TOTAL TESTS=%0d ERRORS=%0d",tests,errors);
        if (errors==0) $display("EX STAGE: pruebas completadas correctamente");
        else $display("EX STAGE: hay pruebas fallidas");
        $finish;
    end
endmodule
