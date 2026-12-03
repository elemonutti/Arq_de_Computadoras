`timescale 1ns / 1ps
module tb_data_memory;
    reg clk, clock_enable, mem_read, mem_write;
    reg [31:0] address, write_data;
    reg [2:0] funct3;
    wire [31:0] read_data;
    wire read_valid, access_error;
    integer errors;

    data_memory #(.ADDR_WIDTH(8)) dut(
        .clk(clk),.clock_enable(clock_enable),.mem_read(mem_read),.mem_write(mem_write),
        .address(address),.write_data(write_data),.funct3(funct3),
        .read_data(read_data),.read_valid(read_valid),.access_error(access_error)
    );
    always #5 clk=~clk;

    task wr;
        input [31:0] a; input [2:0] f; input [31:0] d; input e;
        input [255:0] n;
        begin
            @(negedge clk); address=a; funct3=f; write_data=d; mem_read=0; mem_write=1;
            @(posedge clk); #1;
            if(access_error !== e) begin $display("ERROR: %0s",n); errors=errors+1; end
            else $display("OK: %0s",n);
            @(negedge clk); mem_write=0;
        end
    endtask

    task rd;
        input [31:0] a; input [2:0] f; input [31:0] d;
        input v,e; input [255:0] n;
        begin
            @(negedge clk); address=a; funct3=f; mem_read=1; mem_write=0;
            @(posedge clk); #1;
            if(read_data !== d || read_valid !== v || access_error !== e) begin
                $display("ERROR: %0s data=%h expected=%h valid=%b err=%b",n,read_data,d,read_valid,access_error);
                errors=errors+1;
            end else $display("OK: %0s | data=%h",n,read_data);
            @(negedge clk); mem_read=0;
        end
    endtask

    initial begin
        clk=0; clock_enable=1; mem_read=0; mem_write=0; address=0; write_data=0; funct3=0; errors=0;
        wr(0,3'b010,32'h1234FF80,0,"SW aligned word");
        rd(0,3'b000,32'hFFFFFF80,1,0,"LB lane 0 sign extends");
        rd(0,3'b100,32'h00000080,1,0,"LBU lane 0 zero extends");
        rd(1,3'b000,32'hFFFFFFFF,1,0,"LB lane 1 sign extends");
        rd(2,3'b100,32'h00000034,1,0,"LBU lane 2");
        rd(0,3'b001,32'hFFFFFF80,1,0,"LH lower half sign extends");
        rd(2,3'b101,32'h00001234,1,0,"LHU upper half zero extends");
        wr(2,3'b001,32'h0000ABCD,0,"SH upper halfword");
        rd(0,3'b010,32'hABCDFF80,1,0,"LW sees SH update");
        wr(1,3'b000,32'h00000055,0,"SB byte lane 1");
        rd(0,3'b010,32'hABCD5580,1,0,"LW sees SB update");
        rd(1,3'b001,32'hABCD5580,0,1,"misaligned LH rejected");
        rd(2,3'b010,32'hABCD5580,0,1,"misaligned LW rejected");
        wr(1,3'b001,32'h00001234,1,"misaligned SH rejected");
        wr(2,3'b010,32'hFFFFFFFF,1,"misaligned SW rejected");
        rd(32'h400,3'b010,32'hABCD5580,0,1,"out-of-range LW rejected");

        if(errors==0) $display("TOTAL TESTS=16 ERRORS=0");
        else $display("TOTAL ERRORS=%0d",errors);
        if(errors==0) $display("DATA MEMORY: pruebas completadas correctamente");
        else $display("DATA MEMORY: hay pruebas fallidas");
        $finish;
    end
endmodule
