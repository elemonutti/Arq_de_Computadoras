`timescale 1ns / 1ps

module tb_if_stage;

    reg clk, rst;
    reg fetch_enable;
    reg [31:0] next_pc;
    reg if_id_stall, if_id_flush;

    wire [31:0] pc_current, pc_plus4_current;
    wire if_id_valid;
    wire [31:0] if_id_pc, if_id_pc4, if_id_instruction;

    integer errors;
    integer tests;

    if_stage #(
        .ADDR_WIDTH(4),
        .INIT_FILE("")
    ) dut (
        .clk(clk),
        .rst(rst),
        .fetch_enable(fetch_enable),
        .advance(1'b1),
        .next_pc(next_pc),
        .if_id_stall(if_id_stall),
        .if_id_flush(if_id_flush),
        .pc_current(pc_current),
        .pc_plus4_current(pc_plus4_current),
        .if_id_valid(if_id_valid),
        .if_id_pc(if_id_pc),
        .if_id_pc4(if_id_pc4),
        .if_id_instruction(if_id_instruction)
    );

    always #5 clk = ~clk;

    task check_tuple;
        input [31:0] exp_pc, exp_pc4, exp_instruction;
        input [255:0] test_name;
        begin
            if (if_id_valid !== 1'b1 ||
                if_id_pc !== exp_pc ||
                if_id_pc4 !== exp_pc4 ||
                if_id_instruction !== exp_instruction) begin
                $display("ERROR: %0s | valid=%b pc=%h pc4=%h instr=%h",
                    test_name, if_id_valid, if_id_pc, if_id_pc4, if_id_instruction);
                errors = errors + 1;
            end
            else begin
                $display("OK: %0s | pc=%h pc4=%h instr=%h",
                    test_name, if_id_pc, if_id_pc4, if_id_instruction);
            end
            tests = tests + 1;
        end
    endtask

    initial begin
        clk=0;
        rst=1;
        fetch_enable=0;
        next_pc=0;
        if_id_stall=0;
        if_id_flush=0;
        errors=0;
        tests=0;

        // Program contents loaded directly for deterministic simulation.
        dut.imem_inst.mem[0] = 32'h00500093; // addi x1,x0,5
        dut.imem_inst.mem[1] = 32'h00A00113; // addi x2,x0,10
        dut.imem_inst.mem[2] = 32'h002081B3; // add x3,x1,x2

        repeat (2) @(posedge clk);
        #1;
        rst=0;
        fetch_enable=1;
        next_pc=32'h00000004;

        // Request at PC=0 is sampled by IMEM on this edge.
        @(posedge clk); #1;
        next_pc=32'h00000008;

        // The response for PC=0 is captured into IF/ID on this edge.
        @(posedge clk); #1;
        check_tuple(32'h00000000,32'h00000004,32'h00500093,
                    "first instruction keeps matching PC and PC+4");

        // The response for PC=4 is captured on the next edge.
        next_pc=32'h0000000C;
        @(posedge clk); #1;
        check_tuple(32'h00000004,32'h00000008,32'h00A00113,
                    "second instruction keeps matching PC and PC+4");

        // The response for PC=8 is captured on the following edge.
        next_pc=32'h00000010;
        @(posedge clk); #1;
        check_tuple(32'h00000008,32'h0000000C,32'h002081B3,
                    "third instruction keeps matching PC and PC+4");

        // Stall IF/ID and stop new fetch requests: tuple must remain stable.
        fetch_enable=0;
        if_id_stall=1;
        repeat (2) @(posedge clk);
        #1;
        check_tuple(32'h00000008,32'h0000000C,32'h002081B3,
                    "IF/ID stall holds instruction and address");

        // Flush inserts an invalid bubble.
        if_id_stall=0;
        if_id_flush=1;
        @(posedge clk); #1;
        if (if_id_valid !== 1'b0) begin
            $display("ERROR: IF/ID flush did not clear valid");
            errors=errors+1;
        end
        else $display("OK: IF/ID flush inserts invalid bubble");
        tests=tests+1;

        // Synchronous reset clears PC and IF/ID state.
        if_id_flush=0;
        rst=1;
        @(posedge clk); #1;
        if (pc_current !== 32'h00000000 || if_id_valid !== 1'b0) begin
            $display("ERROR: reset did not clear PC/IF_ID");
            errors=errors+1;
        end
        else $display("OK: reset clears PC and IF/ID valid");
        tests=tests+1;

        if (errors==0)
            $display("TOTAL TESTS=%0d ERRORS=0",tests);
        else
            $display("TOTAL TESTS=%0d ERRORS=%0d",tests,errors);

        if (errors==0) $display("IF STAGE: pruebas completadas correctamente");
        else $display("IF STAGE: hay pruebas fallidas");
        $finish;
    end
endmodule
