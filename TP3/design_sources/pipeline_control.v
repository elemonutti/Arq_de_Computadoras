`timescale 1ns / 1ps

// Global control for the five-stage RV32I pipeline.
//
// Inputs:
//   load_use_hazard : asserted by hazard_detection_unit.
//   memory_wait     : asserted by mem_stage while a synchronous LOAD is launched.
//   redirect_valid  : asserted by ex_stage for a taken branch or jump.
//
// Priority:
//   1. Reset
//   2. Memory wait (hold the younger stages and the EX/MEM load)
//   3. Load-use hazard (hold PC and IF/ID, inject a bubble into ID/EX)
//   4. Branch/jump redirect
//   5. Normal sequential execution
//
// Because Instruction Memory is synchronous and shares fetch_enable with
// the Program Counter, a redirect needs two consecutive IF/ID flush edges:
//   - redirect edge: discard the response already in flight;
//   - following edge: discard the wrong-path request made on redirect edge.
// The target instruction is then captured on the next edge.
module pipeline_control (
    input  wire clk,
    input  wire rst,
    input  wire advance_enable,

    input  wire load_use_hazard,
    input  wire memory_wait,
    input  wire redirect_valid,
    input  wire halt_detect,
    input  wire program_end_detect,
    input  wire pipeline_empty,

    output reg  halted,
    output reg  program_done,
    output reg  program_end_pending,
    output reg  fetch_enable,
    output reg  if_id_stall,
    output reg  if_id_flush,
    output reg  id_ex_stall,
    output reg  id_ex_flush,
    output reg  ex_mem_stall,
    output reg  ex_mem_flush,
    output reg  mem_wb_stall,
    output reg  mem_wb_flush,

    output reg  redirect_accept,
    output reg  redirect_pending
);

    reg redirect_flush_pending;
    reg halt_pending;
    reg program_end_capture_pending;
    reg program_end_drain_pending;

    // HALT is latched only after higher-priority older operations have been
    // handled. Once latched, fetch stops and IF/ID is continuously flushed
    // while older instructions drain through EX/MEM and MEM/WB.
    always @(posedge clk) begin
        if (rst) begin
            halt_pending <= 1'b0;
            halted <= 1'b0;
        end
        else if (advance_enable) begin
            if (halt_detect && !memory_wait && !load_use_hazard && !redirect_valid && !redirect_flush_pending)
                halt_pending <= 1'b1;

            if (halt_pending && pipeline_empty)
                halted <= 1'b1;
        end
    end

    // Program-end handling for a synchronous instruction memory:
    // 1) detect that PC has reached the exclusive byte limit;
    // 2) disable new fetches for one edge so the final outstanding IMEM
    //    response can be captured into IF/ID;
    // 3) on the next edge, allow ID to consume that final IF/ID instruction
    //    while flushing IF/ID, then keep draining older stages;
    // 4) assert program_done only when every valid bit has cleared.
    always @(posedge clk) begin
        if (rst) begin
            program_end_capture_pending <= 1'b0;
            program_end_drain_pending <= 1'b0;
            program_done <= 1'b0;
        end
        else if (advance_enable) begin
            if (redirect_accept) begin
                // P2: an older branch/jump has redirected the PC. The end of
                // program was detected on the wrong (sequential) path, so it
                // is cancelled. It is detected again if the new PC is also
                // beyond the program length.
                program_end_capture_pending <= 1'b0;
                program_end_drain_pending <= 1'b0;
            end
            else if (program_end_detect && !memory_wait && !load_use_hazard &&
                !redirect_valid && !redirect_flush_pending &&
                !halt_pending && !halted &&
                !program_end_capture_pending && !program_end_drain_pending)
                program_end_capture_pending <= 1'b1;
            else if (program_end_capture_pending) begin
                program_end_capture_pending <= 1'b0;
                program_end_drain_pending <= 1'b1;
            end

            // Completion ends the pending/drain phase. Keep program_done
            // asserted as the terminal status, but deassert end_pending once
            // every valid pipeline stage has drained.
            if (program_end_drain_pending && pipeline_empty) begin
                program_done <= 1'b1;
                program_end_drain_pending <= 1'b0;
            end
        end
    end

    // Expose the pending state for verification/debugging.
    always @(*) begin
        redirect_pending = redirect_flush_pending;
        program_end_pending = program_end_capture_pending ||
                              program_end_drain_pending;
    end

    // One-cycle state remembers that a redirect was accepted.
    // This extends IF/ID invalidation to cover the synchronous IMEM response.
    always @(posedge clk) begin
        if (rst)
            redirect_flush_pending <= 1'b0;
        else if (advance_enable)
            redirect_flush_pending <= redirect_accept;
    end

    always @(*) begin
        // Default: normal pipeline advance.
        fetch_enable  = 1'b1;
        if_id_stall   = 1'b0;
        if_id_flush   = 1'b0;
        id_ex_stall   = 1'b0;
        id_ex_flush   = 1'b0;
        ex_mem_stall  = 1'b0;
        ex_mem_flush  = 1'b0;
        mem_wb_stall  = 1'b0;
        mem_wb_flush  = 1'b0;
        redirect_accept = 1'b0;

        if (rst) begin
            fetch_enable = 1'b0;
        end
        else if (memory_wait) begin
            // The load in EX/MEM must remain stable until its synchronous
            // read has been launched. All younger stages are held as well.
            fetch_enable = 1'b0;
            if_id_stall  = 1'b1;
            id_ex_stall  = 1'b1;
            ex_mem_stall = 1'b1;
            // P4: also hold MEM/WB. Otherwise the instruction held in ID/EX
            // loses its MEM/WB forwarding source (it retires to the Register
            // File, but ID/EX keeps the stale operand read in ID).
            mem_wb_stall = 1'b1;
        end
        else if (load_use_hazard) begin
            // The load advances from ID/EX to EX/MEM, while the dependent
            // instruction remains in IF/ID and a bubble enters ID/EX.
            fetch_enable = 1'b0;
            if_id_stall  = 1'b1;
            id_ex_flush  = 1'b1;
        end
        else if (redirect_valid) begin
            // The PC takes redirect_target externally. IF/ID and ID/EX
            // discard wrong-path instructions.
            redirect_accept = 1'b1;
            if_id_flush = 1'b1;
            id_ex_flush = 1'b1;
        end
        else if (halted || halt_pending || program_done || program_end_drain_pending) begin
            // Keep IF/ID empty while older instructions drain. The clock is
            // not gated; downstream pipeline stages continue to advance.
            fetch_enable = 1'b0;
            if_id_flush = 1'b1;
        end
        else if (program_end_capture_pending || program_end_detect) begin
            // Stop issuing requests. Do not flush yet: the final synchronous
            // IMEM response must be captured and then consumed by ID.
            fetch_enable = 1'b0;
            // P3: if a redirect was accepted on the previous edge, the
            // response in flight belongs to the wrong path: discard it.
            if (redirect_flush_pending)
                if_id_flush = 1'b1;
        end
        else if (redirect_flush_pending) begin
            // A redirect has priority over a younger instruction that may
            // appear in the synchronous response being discarded.
            if_id_flush = 1'b1;
        end
        else if (halt_detect) begin
            // Stop issuing requests as soon as HALT is accepted and discard
            // any synchronous instruction-memory response already in flight.
            fetch_enable = 1'b0;
            if_id_flush = 1'b1;
        end
    end

endmodule
