`timescale 1ns / 1ps

module tb_mem_stage;

    reg clk, rst;
    reg ex_mem_valid;
    reg [31:0] ex_mem_pc4, ex_mem_alu_result, ex_mem_store_data;
    reg [4:0] ex_mem_rd;
    reg [2:0] ex_mem_funct3;
    reg [1:0] ex_mem_wb_sel;
    reg ex_mem_reg_write, ex_mem_mem_read, ex_mem_mem_write;
    reg advance, mem_wb_stall, mem_wb_flush;

    wire stall_ex_mem, mem_wb_valid;
    wire [31:0] mem_wb_pc4, mem_wb_alu_result, mem_wb_memory_data;
    wire [4:0] mem_wb_rd;
    wire [1:0] mem_wb_wb_sel;
    wire mem_wb_reg_write;
    wire memory_read_valid, memory_access_error;

    integer errors, tests;

    mem_stage #(.ADDR_WIDTH(4)) dut (
        .clk(clk), .rst(rst),
        .ex_mem_valid(ex_mem_valid),
        .ex_mem_pc4(ex_mem_pc4),
        .ex_mem_alu_result(ex_mem_alu_result),
        .ex_mem_store_data(ex_mem_store_data),
        .ex_mem_rd(ex_mem_rd),
        .ex_mem_funct3(ex_mem_funct3),
        .ex_mem_wb_sel(ex_mem_wb_sel),
        .ex_mem_reg_write(ex_mem_reg_write),
        .ex_mem_mem_read(ex_mem_mem_read),
        .ex_mem_mem_write(ex_mem_mem_write),
        .advance(advance),
        .mem_wb_stall(mem_wb_stall),
        .mem_wb_flush(mem_wb_flush),
        .stall_ex_mem(stall_ex_mem),
        .mem_wb_valid(mem_wb_valid),
        .mem_wb_pc4(mem_wb_pc4),
        .mem_wb_alu_result(mem_wb_alu_result),
        .mem_wb_memory_data(mem_wb_memory_data),
        .mem_wb_rd(mem_wb_rd),
        .mem_wb_wb_sel(mem_wb_wb_sel),
        .mem_wb_reg_write(mem_wb_reg_write),
        .memory_read_valid(memory_read_valid),
        .memory_access_error(memory_access_error)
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
        ex_mem_valid=0; ex_mem_pc4=0; ex_mem_alu_result=0;
        ex_mem_store_data=0; ex_mem_rd=0; ex_mem_funct3=0;
        ex_mem_wb_sel=0; ex_mem_reg_write=0;
        ex_mem_mem_read=0; ex_mem_mem_write=0;
        advance=1; mem_wb_stall=0; mem_wb_flush=0;
        errors=0; tests=0;

        tick;
        @(negedge clk); rst=0;

        // Initialize test word 0 to 0x12345680.
        dut.data_mem_inst.mem[0] = 32'h12345680;

        // LW x5, 0(x0): first cycle launches read and stalls EX/MEM.
        ex_mem_valid=1; ex_mem_alu_result=0; ex_mem_rd=5;
        ex_mem_funct3=3'b010; ex_mem_wb_sel=2'b01;
        ex_mem_reg_write=1; ex_mem_mem_read=1; ex_mem_mem_write=0;
        #1;
        check(stall_ex_mem, "load launch requests one-cycle EX/MEM hold");
        tick;
        check(memory_read_valid, "synchronous Data Memory returns read_valid");
        check(!stall_ex_mem, "load leaves launch phase after request");

        // Following edge captures the response into MEM/WB.
        tick;
        check(mem_wb_valid && mem_wb_memory_data==32'h12345680,
              "LW response captured into MEM/WB");
        check(mem_wb_rd==5 && mem_wb_reg_write && mem_wb_wb_sel==2'b01,
              "LW destination and write-back controls preserved");

        // LBU from byte lane 1.
        @(negedge clk);
        ex_mem_alu_result=1; ex_mem_rd=6; ex_mem_funct3=3'b100;
        ex_mem_mem_read=1; ex_mem_reg_write=1; ex_mem_wb_sel=2'b01;
        tick;
        tick;
        check(mem_wb_valid && mem_wb_memory_data==32'h00000056,
              "LBU captures zero-extended selected byte");

        // SW writes a full word and advances without a load wait.
        @(negedge clk);
        ex_mem_alu_result=4; ex_mem_store_data=32'hAABBCCDD;
        ex_mem_funct3=3'b010; ex_mem_mem_read=0; ex_mem_mem_write=1;
        ex_mem_reg_write=0; ex_mem_rd=0; ex_mem_wb_sel=0;
        #1;
        check(!stall_ex_mem, "store does not request load wait");
        tick;
        check(dut.data_mem_inst.mem[1]==32'hAABBCCDD,
              "SW commits word to Data Memory");

        // ALU-only instruction passes through with no memory access.
        @(negedge clk);
        ex_mem_mem_write=0; ex_mem_mem_read=0;
        ex_mem_valid=1; ex_mem_alu_result=32'hCAFEBABE;
        ex_mem_pc4=32'h104; ex_mem_rd=9;
        ex_mem_reg_write=1; ex_mem_wb_sel=2'b00;
        tick;
        check(mem_wb_valid && mem_wb_alu_result==32'hCAFEBABE &&
              mem_wb_rd==9 && mem_wb_reg_write,
              "non-memory ALU result passes to MEM/WB");

        // Misaligned word load: memory reports access_error.
        @(negedge clk);
        ex_mem_alu_result=2; ex_mem_funct3=3'b010;
        ex_mem_mem_read=1; ex_mem_mem_write=0;
        tick;
        check(memory_access_error, "misaligned LW reports access_error");

        if (errors==0) $display("TOTAL TESTS=%0d ERRORS=0",tests);
        else $display("TOTAL TESTS=%0d ERRORS=%0d",tests,errors);
        if (errors==0) $display("MEM STAGE: pruebas completadas correctamente");
        else $display("MEM STAGE: hay pruebas fallidas");
        $finish;
    end
endmodule
