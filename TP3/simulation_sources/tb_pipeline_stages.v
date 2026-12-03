`timescale 1ns / 1ps

module tb_pipeline_stages;

    reg clk, rst, advance, stall, flush, in_valid;
    reg [31:0] pc, pc4, instruction;
    wire if_valid;
    wire [31:0] if_pc, if_pc4, if_instruction;
    integer errors;

    IF_ID dut (
        .clk(clk), .rst(rst), .advance(advance), .stall(stall),
        .flush(flush), .in_valid(in_valid),
        .pc_in(pc), .pc4_in(pc4), .instruction_in(instruction),
        .out_valid(if_valid), .pc_out(if_pc), .pc4_out(if_pc4),
        .instruction_out(if_instruction)
    );

    always #5 clk = ~clk;

    task check_if;
        input [31:0] e_pc, e_pc4, e_instruction;
        input e_valid;
        input [255:0] name;
        begin
            #1;
            if ((if_pc !== e_pc) || (if_pc4 !== e_pc4) ||
                (if_instruction !== e_instruction) || (if_valid !== e_valid)) begin
                $display("ERROR: %0s", name);
                $display("PC=%h/%h PC4=%h/%h INST=%h/%h VALID=%b/%b",
                    if_pc,e_pc,if_pc4,e_pc4,if_instruction,e_instruction,if_valid,e_valid);
                errors = errors + 1;
            end else $display("OK: %0s", name);
        end
    endtask

    initial begin
        clk=0; rst=0; advance=1; stall=0; flush=0; in_valid=0;
        pc=0; pc4=0; instruction=0; errors=0;

        @(negedge clk); rst=1;
        @(posedge clk); #1;
        check_if(0,0,0,0,"IF/ID reset");
        @(negedge clk); rst=0;

        pc=32'h1000; pc4=32'h1004; instruction=32'h002081B3; in_valid=1;
        @(posedge clk); #1;
        check_if(32'h1000,32'h1004,32'h002081B3,1,"IF/ID captures PC, PC+4 and instruction");

        @(negedge clk); stall=1; pc=32'h2000; pc4=32'h2004; instruction=32'hFFFFFFFF;
        @(posedge clk); #1;
        check_if(32'h1000,32'h1004,32'h002081B3,1,"IF/ID stall holds all fields");

        @(negedge clk); flush=1;
        @(posedge clk); #1;
        check_if(0,0,0,0,"IF/ID flush clears fields and valid");

        @(negedge clk); flush=0; stall=0; pc=32'h3000; pc4=32'h3004;
        instruction=32'h00510093; in_valid=1;
        @(posedge clk); #1;
        check_if(32'h3000,32'h3004,32'h00510093,1,"IF/ID captures next instruction");

        if (errors==0) $display("TOTAL TESTS=5 ERRORS=0");
        else $display("TOTAL ERRORS=%0d",errors);
        if (errors==0) $display("PIPELINE STAGES: pruebas completadas correctamente");
        else $display("PIPELINE STAGES: hay pruebas fallidas");
        $finish;
    end
endmodule
