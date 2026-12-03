`timescale 1ns / 1ps

// Generic pipeline register with instruction-valid tracking.
// Instantiate with the required DATA_WIDTH for IF/ID, ID/EX,
// EX/MEM or MEM/WB.
//
// Priority:
// 1. rst: clear data and valid.
// 2. flush: inject a bubble (valid=0).
// 3. stall: hold current contents.
// 4. advance: capture new data and valid.
// If advance=0, state is held.
module pipeline_reg #(
    parameter DATA_WIDTH = 32
) (
    input  wire                  clk,
    input  wire                  rst,
    input  wire                  advance,
    input  wire                  stall,
    input  wire                  flush,
    input  wire                  in_valid,
    input  wire [DATA_WIDTH-1:0] data_in,

    output reg  [DATA_WIDTH-1:0] data_out,
    output reg                   out_valid
);

    always @(posedge clk) begin
        if (rst) begin
            data_out  <= {DATA_WIDTH{1'b0}};
            out_valid <= 1'b0;
        end
        else if (advance) begin
            if (flush) begin
                data_out  <= {DATA_WIDTH{1'b0}};
                out_valid <= 1'b0;
            end
            else if (!stall) begin
                data_out  <= data_in;
                out_valid <= in_valid;
            end
        end
    end

endmodule
