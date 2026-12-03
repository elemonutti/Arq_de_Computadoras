`timescale 1ns / 1ps

module tb_hazard_detection_unit;

    reg if_id_valid;
    reg [31:0] if_id_instruction;
    reg id_ex_valid, id_ex_mem_read;
    reg [4:0] id_ex_rd;
    wire pc_stall, if_id_stall, id_ex_flush;
    integer errors;

    hazard_detection_unit dut (
        .if_id_valid(if_id_valid),
        .if_id_instruction(if_id_instruction),
        .id_ex_valid(id_ex_valid),
        .id_ex_mem_read(id_ex_mem_read),
        .id_ex_rd(id_ex_rd),
        .pc_stall(pc_stall),
        .if_id_stall(if_id_stall),
        .id_ex_flush(id_ex_flush)
    );

    task check;
        input e_pc_stall, e_if_id_stall, e_id_ex_flush;
        input [255:0] name;
        begin
            #1;
            if (pc_stall !== e_pc_stall ||
                if_id_stall !== e_if_id_stall ||
                id_ex_flush !== e_id_ex_flush) begin
                $display("ERROR: %0s | pc=%b/%b if_id=%b/%b id_ex_flush=%b/%b",
                    name, pc_stall,e_pc_stall,if_id_stall,e_if_id_stall,id_ex_flush,e_id_ex_flush);
                errors = errors + 1;
            end
            else $display("OK: %0s | pc_stall=%b if_id_stall=%b id_ex_flush=%b",
                name,pc_stall,if_id_stall,id_ex_flush);
        end
    endtask

    // Encode helpers: add x3,x1,x2 ; addi x3,x1,7 ; sw x2,0(x1)
    initial begin
        if_id_valid=1;
        if_id_instruction=32'h002081B3; // add x3,x1,x2
        id_ex_valid=1;
        id_ex_mem_read=1;
        id_ex_rd=5'd1;
        errors=0;

        check(1,1,1,"load-use hazard on rs1");

        // Dependency through rs2 in R-type.
        if_id_instruction=32'h002081B3; // add x3,x1,x2
        id_ex_rd=5'd2;
        check(1,1,1,"load-use hazard on rs2");

        // I-type uses rs1, but immediate bits must not be treated as rs2.
        if_id_instruction=32'h00708193; // addi x3,x1,7
        id_ex_rd=5'd7;
        check(0,0,0,"I-type immediate is not mistaken for rs2");

        // I-type dependency through rs1.
        id_ex_rd=5'd1;
        check(1,1,1,"I-type load-use dependency on rs1");

        // Store consumes both rs1 and rs2.
        if_id_instruction=32'h0020A023; // sw x2,0(x1)
        id_ex_rd=5'd2;
        check(1,1,1,"store data dependency on rs2");

        // x0 cannot create a load-use dependency.
        id_ex_rd=5'd0;
        check(0,0,0,"rd x0 does not cause a stall");

        // Invalid pipeline entries must not cause a stall.
        id_ex_rd=5'd1;
        if_id_valid=0;
        check(0,0,0,"invalid IF/ID entry does not cause a stall");
        if_id_valid=1;
        id_ex_valid=0;
        check(0,0,0,"invalid ID/EX entry does not cause a stall");

        // A non-load instruction in ID/EX does not trigger this detector.
        id_ex_valid=1;
        id_ex_mem_read=0;
        check(0,0,0,"non-load instruction does not cause a load-use stall");

        if (errors==0) $display("TOTAL TESTS=9 ERRORS=0");
        else $display("TOTAL ERRORS=%0d",errors);
        if (errors==0) $display("HAZARD DETECTION UNIT: pruebas completadas correctamente");
        else $display("HAZARD DETECTION UNIT: hay pruebas fallidas");
        $finish;
    end
endmodule
