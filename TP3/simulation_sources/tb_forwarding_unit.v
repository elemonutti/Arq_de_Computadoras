`timescale 1ns / 1ps

module tb_forwarding_unit;

    reg [4:0] id_ex_rs1, id_ex_rs2;
    reg [4:0] ex_mem_rd, mem_wb_rd;
    reg ex_mem_reg_write, ex_mem_mem_read, mem_wb_reg_write;
    wire [1:0] forward_a, forward_b;
    integer errors;

    forwarding_unit dut (
        .id_ex_rs1(id_ex_rs1),
        .id_ex_rs2(id_ex_rs2),
        .ex_mem_rd(ex_mem_rd),
        .ex_mem_reg_write(ex_mem_reg_write),
        .ex_mem_mem_read(ex_mem_mem_read),
        .mem_wb_rd(mem_wb_rd),
        .mem_wb_reg_write(mem_wb_reg_write),
        .forward_a(forward_a),
        .forward_b(forward_b)
    );

    task check;
        input [1:0] expected_a, expected_b;
        input [255:0] test_name;
        begin
            #1;
            if (forward_a !== expected_a || forward_b !== expected_b) begin
                $display("ERROR: %0s | A=%b expected=%b B=%b expected=%b",
                         test_name, forward_a, expected_a, forward_b, expected_b);
                errors = errors + 1;
            end
            else $display("OK: %0s | forward_a=%b forward_b=%b",
                          test_name, forward_a, forward_b);
        end
    endtask

    initial begin
        id_ex_rs1=0; id_ex_rs2=0;
        ex_mem_rd=0; ex_mem_reg_write=0; ex_mem_mem_read=0;
        mem_wb_rd=0; mem_wb_reg_write=0;
        errors=0;

        id_ex_rs1=5'd1; id_ex_rs2=5'd2;
        check(2'b00,2'b00,"no data dependency");

        ex_mem_rd=5'd1; ex_mem_reg_write=1;
        check(2'b10,2'b00,"EX/MEM forwards operand A");

        id_ex_rs1=5'd3; id_ex_rs2=5'd1;
        check(2'b00,2'b10,"EX/MEM forwards operand B");

        ex_mem_reg_write=0;
        mem_wb_rd=5'd3; mem_wb_reg_write=1;
        check(2'b01,2'b00,"MEM/WB forwards operand A");

        id_ex_rs2=5'd3;
        check(2'b01,2'b01,"MEM/WB forwards both operands");

        ex_mem_rd=5'd3; ex_mem_reg_write=1; ex_mem_mem_read=0;
        check(2'b10,2'b10,"EX/MEM has priority over MEM/WB");

        // EX/MEM load matches rs1; older MEM/WB matches rs1 too.
        // The older value must not be selected over the newer load.
        ex_mem_mem_read=1;
        check(2'b00,2'b00,"EX/MEM load blocks older MEM/WB match");

        // Independent source: load blocks A, while MEM/WB can still feed B.
        id_ex_rs1=5'd3; id_ex_rs2=5'd4;
        ex_mem_rd=5'd3; mem_wb_rd=5'd4;
        check(2'b00,2'b01,"load blocks only its matching source");

        id_ex_rs1=5'd0; id_ex_rs2=5'd0;
        ex_mem_rd=5'd0; mem_wb_rd=5'd0;
        ex_mem_mem_read=0;
        check(2'b00,2'b00,"x0 is excluded from forwarding");

        id_ex_rs1=5'd4; id_ex_rs2=5'd5;
        ex_mem_rd=5'd4; ex_mem_reg_write=0;
        mem_wb_rd=5'd5; mem_wb_reg_write=0;
        check(2'b00,2'b00,"disabled RegWrite prevents forwarding");

        if (errors==0) $display("TOTAL TESTS=10 ERRORS=0");
        else $display("TOTAL ERRORS=%0d",errors);
        if (errors==0) $display("FORWARDING UNIT: pruebas completadas correctamente");
        else $display("FORWARDING UNIT: hay pruebas fallidas");
        $finish;
    end
endmodule

