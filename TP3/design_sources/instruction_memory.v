`timescale 1ns / 1ps

// RV32I instruction memory (read-only during normal processor operation).
// Synchronous read: output updates on rising edge when enable=1.
// Byte address is converted to a word index (PC[ADDR_WIDTH+1:2]).
// Default depth: 256 words = 1 KiB.
// Uninitialized locations are filled with the RISC-V NOP encoding.
module instruction_memory #(
    parameter ADDR_WIDTH = 8,
    parameter INIT_FILE  = "program.hex"
) (
    input  wire        clk,
    input  wire        enable,
    input  wire [31:0] address,
    output reg  [31:0] instruction,
    output reg         valid,

    // Runtime programming port. Keep write_enable low during normal fetch.
    input  wire        write_enable,
    input  wire [31:0] write_address,
    input  wire [31:0] write_data
);

    localparam DEPTH = (1 << ADDR_WIDTH);
    localparam [31:0] NOP = 32'h00000013; // addi x0, x0, 0

    reg [31:0] mem [0:DEPTH-1];
    integer i;
    wire address_aligned;
    wire address_in_range;
    wire [ADDR_WIDTH-1:0] word_index;

    wire write_address_aligned;
    wire write_address_in_range;
    wire [ADDR_WIDTH-1:0] write_word_index;
    wire write_active;

    assign address_aligned  = (address[1:0] == 2'b00);
    assign address_in_range = (address[31:ADDR_WIDTH+2] == 0);
    assign word_index       = address[ADDR_WIDTH+1:2];

    assign write_address_aligned  = (write_address[1:0] == 2'b00);
    assign write_address_in_range = (write_address[31:ADDR_WIDTH+2] == 0);
    assign write_word_index       = write_address[ADDR_WIDTH+1:2];

    // Case equality keeps old named-port instantiations safe when the new
    // programming input is left unconnected (Z in simulation).
    assign write_active = (write_enable === 1'b1);

    // Initialize unused words as NOP, then optionally load program contents.
    // For FPGA synthesis, INIT_FILE should point to a project-added .hex file.
    initial begin
        for (i = 0; i < DEPTH; i = i + 1)
            mem[i] = NOP;

        if (INIT_FILE != "")
            $readmemh(INIT_FILE, mem);
    end

    // Synchronous read and runtime write.
    // A write has priority over a fetch in the same cycle. The processor is
    // globally paused by riscv_pipeline while write_enable is asserted.
    // Keeping the read outputs unchanged during a write preserves the last
    // synchronous response until normal fetching resumes.
    always @(posedge clk) begin
        if (write_active) begin
            if (write_address_aligned && write_address_in_range)
                mem[write_word_index] <= write_data;
        end
        else if (enable) begin
            if (address_aligned && address_in_range) begin
                instruction <= mem[word_index];
                valid <= 1'b1;
            end
            else begin
                instruction <= NOP;
                valid <= 1'b0;
            end
        end
    end

endmodule
