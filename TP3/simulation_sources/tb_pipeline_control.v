`timescale 1ns / 1ps

module tb_pipeline_control;

    reg clk, rst;
    reg load_use_hazard, memory_wait, redirect_valid;

    wire fetch_enable;
    wire if_id_stall, if_id_flush;
    wire id_ex_stall, id_ex_flush;
    wire ex_mem_stall, ex_mem_flush;
    wire mem_wb_stall, mem_wb_flush;
    wire redirect_accept, redirect_pending;

    integer errors, tests;

    pipeline_control dut (
        .clk(clk),
        .rst(rst),
        .advance_enable(1'b1),
        .load_use_hazard(load_use_hazard),
        .memory_wait(memory_wait),
        .redirect_valid(redirect_valid),
        .fetch_enable(fetch_enable),
        .if_id_stall(if_id_stall),
        .if_id_flush(if_id_flush),
        .id_ex_stall(id_ex_stall),
        .id_ex_flush(id_ex_flush),
        .ex_mem_stall(ex_mem_stall),
        .ex_mem_flush(ex_mem_flush),
        .mem_wb_stall(mem_wb_stall),
        .mem_wb_flush(mem_wb_flush),
        .redirect_accept(redirect_accept),
        .redirect_pending(redirect_pending)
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
            else begin
                $display("OK: %0s", name);
            end
            tests = tests + 1;
        end
    endtask

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    initial begin
        clk=0;
        rst=1;
        load_use_hazard=0;
        memory_wait=0;
        redirect_valid=0;
        errors=0;
        tests=0;

        #1;
        check(!fetch_enable, "reset disables instruction fetch");
        tick;
        @(negedge clk);
        rst=0;

        // 1. Normal operation.
        #1;
        check(fetch_enable && !if_id_stall && !if_id_flush &&
              !id_ex_stall && !id_ex_flush &&
              !ex_mem_stall && !mem_wb_stall,
              "normal operation advances all pipeline stages");

        // 2. Classic load-use hazard.
        @(negedge clk);
        load_use_hazard=1;
        #1;
        check(!fetch_enable && if_id_stall && id_ex_flush &&
              !id_ex_stall && !ex_mem_stall,
              "load-use holds PC and IF/ID and inserts ID/EX bubble");

        // 3. Release load-use hazard.
        @(negedge clk);
        load_use_hazard=0;
        #1;
        check(fetch_enable && !if_id_stall && !id_ex_flush,
              "pipeline resumes after load-use hazard");

        // 4. Synchronous data-memory wait.
        @(negedge clk);
        memory_wait=1;
        #1;
        check(!fetch_enable && if_id_stall && id_ex_stall &&
              ex_mem_stall && !mem_wb_stall,
              "memory wait holds front end, ID/EX and EX/MEM");

        // 5. Memory wait has priority over a pending redirect.
        redirect_valid=1;
        #1;
        check(!redirect_accept && !if_id_flush && id_ex_stall &&
              ex_mem_stall,
              "memory wait defers redirect without losing its instruction");

        // 6. Once memory wait ends, redirect is accepted.
        @(negedge clk);
        memory_wait=0;
        #1;
        check(redirect_accept && if_id_flush && id_ex_flush &&
              fetch_enable,
              "redirect is accepted after memory wait");

        // Clock edge records pending flush.
        tick;
        check(redirect_pending && if_id_flush,
              "redirect schedules an additional IF/ID flush cycle");

        // Redirect signal should have disappeared after branch leaves ID/EX.
        @(negedge clk);
        redirect_valid=0;
        #1;
        check(redirect_pending && if_id_flush && fetch_enable,
              "pending flush discards synchronous wrong-path response");

        tick;
        check(!redirect_pending,
              "redirect pending state clears after extra flush edge");

        @(negedge clk);
        #1;
        check(!if_id_flush && fetch_enable,
              "target-path fetching resumes after redirect flushes");

        // 7. MEM/WB and EX/MEM are never flushed by a control redirect.
        check(!ex_mem_flush && !mem_wb_flush,
              "older instructions in EX/MEM and MEM/WB are preserved");

        // 8. Reset clears pending redirect state.
        @(negedge clk);
        redirect_valid=1;
        #1;
        check(redirect_accept, "new redirect can be accepted");
        tick;
        check(redirect_pending, "redirect pending state is set");
        @(negedge clk);
        rst=1;
        #1;
        check(!fetch_enable, "reset disables fetch");
        tick;
        check(!redirect_pending, "reset clears pending redirect state");

        if (errors==0)
            $display("TOTAL TESTS=%0d ERRORS=0", tests);
        else
            $display("TOTAL TESTS=%0d ERRORS=%0d", tests, errors);

        if (errors==0)
            $display("PIPELINE CONTROL: pruebas completadas correctamente");
        else
            $display("PIPELINE CONTROL: hay pruebas fallidas");

        $finish;
    end

endmodule
