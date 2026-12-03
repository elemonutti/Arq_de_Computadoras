`timescale 1ns / 1ps

module tb_wb_stage;

    reg mem_wb_valid;
    reg [31:0] mem_wb_alu_result, mem_wb_memory_data, mem_wb_pc4;
    reg [4:0] mem_wb_rd;
    reg [1:0] mem_wb_wb_sel;
    reg mem_wb_reg_write;

    wire wb_reg_write;
    wire [4:0] wb_rd;
    wire [31:0] wb_data;
    wire wb_valid, wb_illegal_sel;

    integer errors, tests;

    wb_stage dut (
        .mem_wb_valid(mem_wb_valid),
        .mem_wb_alu_result(mem_wb_alu_result),
        .mem_wb_memory_data(mem_wb_memory_data),
        .mem_wb_pc4(mem_wb_pc4),
        .mem_wb_rd(mem_wb_rd),
        .mem_wb_wb_sel(mem_wb_wb_sel),
        .mem_wb_reg_write(mem_wb_reg_write),
        .wb_reg_write(wb_reg_write),
        .wb_rd(wb_rd),
        .wb_data(wb_data),
        .wb_valid(wb_valid),
        .wb_illegal_sel(wb_illegal_sel)
    );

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

    initial begin
        mem_wb_valid=1;
        mem_wb_alu_result=32'h12345678;
        mem_wb_memory_data=32'hAABBCCDD;
        mem_wb_pc4=32'h00000104;
        mem_wb_rd=5'd5;
        mem_wb_wb_sel=2'b00;
        mem_wb_reg_write=1;
        errors=0; tests=0;

        #1;
        check(wb_data==32'h12345678 && wb_reg_write && wb_rd==5,
              "ALU result selected for register write");

        mem_wb_wb_sel=2'b01; #1;
        check(wb_data==32'hAABBCCDD && wb_reg_write,
              "Data Memory result selected for register write");

        mem_wb_wb_sel=2'b10; #1;
        check(wb_data==32'h00000104 && wb_reg_write,
              "PC+4 selected for JAL/JALR return address");

        mem_wb_valid=0; #1;
        check(!wb_reg_write && !wb_valid,
              "invalid MEM/WB entry cannot write a register");

        mem_wb_valid=1; mem_wb_rd=0; #1;
        check(!wb_reg_write && wb_rd==0,
              "write to architectural x0 is suppressed");

        mem_wb_rd=5; mem_wb_reg_write=0; #1;
        check(!wb_reg_write,
              "RegWrite low prevents architectural write");

        mem_wb_reg_write=1; mem_wb_wb_sel=2'b11; #1;
        check(wb_illegal_sel && wb_data==0 && !wb_reg_write,
              "unsupported WB selector is flagged and returns zero");

        if (errors==0) $display("TOTAL TESTS=%0d ERRORS=0",tests);
        else $display("TOTAL TESTS=%0d ERRORS=%0d",tests,errors);
        if (errors==0) $display("WB STAGE: pruebas completadas correctamente");
        else $display("WB STAGE: hay pruebas fallidas");
        $finish;
    end
endmodule
