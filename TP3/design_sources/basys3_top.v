`timescale 1ns / 1ps

// Top-level de placa para la Basys 3.
// Envuelve riscv_uart_top y expone solamente los pines físicos que existen:
// clock de 100 MHz, botón central (reset), UART por USB y los 16 LEDs.
// Las salidas de depuración de riscv_uart_top (debug_pc, debug_halted, etc.)
// quedan internas: el estado detallado se consulta por UART.
//
// Clock: el oscilador de 100 MHz entra a un MMCM (MMCME2_BASE) que genera
// SYS_CLK_FREQ. El análisis de timing a 100 MHz dio WNS = -0,640 ns (camino
// forwarding -> comparación de branch en EX -> redirect -> flush de IF/ID),
// por eso el sistema corre a una frecuencia menor. Ver D-94.
// El MMCM es un recurso dedicado de clock: no hay lógica sobre la señal de clock.
module basys3_top #(
    parameter integer SYS_CLK_FREQ  = 80_000_000,   // debe coincidir con la salida del MMCM
    parameter integer BAUD_RATE     = 19_200,
    parameter integer DEBOUNCE_MS   = 10
)(
    input  wire        clk,     // W5  - oscilador de 100 MHz
    input  wire        reset,   // U18 - BTNC, activo en alto
    input  wire        rx,      // B18 - serie desde la PC
    output wire        tx,      // A18 - serie hacia la PC
    output wire [15:0] leds     // LD0..LD15
);

    // ------------------------------------------------------------------
    // Generación del clock del sistema: MMCM instanciado directamente
    // (es la misma primitiva que genera el IP Clocking Wizard).
    //   VCO  = 100 MHz * CLKFBOUT_MULT_F / DIVCLK_DIVIDE = 100 * 8 / 1 = 800 MHz
    //          (rango válido del Artix-7 -1: 600 a 1200 MHz)
    //   clk_sys = VCO / CLKOUT0_DIVIDE_F = 800 / 10 = 80 MHz
    // Para otra frecuencia, cambiar CLKOUT0_DIVIDE_F y SYS_CLK_FREQ juntos
    // (por ejemplo 8.0 -> 100 MHz, 9.0 -> 88,9 MHz, 12.5 -> 64 MHz).
    // ------------------------------------------------------------------
    wire clk_fb;
    wire clk_mmcm_out;
    wire clk_sys;
    wire clk_locked;

    MMCME2_BASE #(
        .BANDWIDTH        ("OPTIMIZED"),
        .CLKIN1_PERIOD    (10.0),     // 100 MHz de entrada
        .DIVCLK_DIVIDE    (1),
        .CLKFBOUT_MULT_F  (8.0),      // VCO = 800 MHz
        .CLKFBOUT_PHASE   (0.0),
        .CLKOUT0_DIVIDE_F (10.0),     // 800 / 10 = 80 MHz
        .CLKOUT0_DUTY_CYCLE(0.5),
        .CLKOUT0_PHASE    (0.0),
        .STARTUP_WAIT     ("FALSE")
    ) mmcm_inst (
        .CLKIN1   (clk),
        .CLKFBIN  (clk_fb),
        .CLKFBOUT (clk_fb),
        .CLKFBOUTB(),
        .CLKOUT0  (clk_mmcm_out),
        .CLKOUT0B (),
        .CLKOUT1  (), .CLKOUT1B(),
        .CLKOUT2  (), .CLKOUT2B(),
        .CLKOUT3  (), .CLKOUT3B(),
        .CLKOUT4  (), .CLKOUT5 (), .CLKOUT6(),
        .LOCKED   (clk_locked),
        .PWRDWN   (1'b0),
        .RST      (1'b0)
    );

    // Buffer global: distribuye el clock generado por la red dedicada.
    BUFG bufg_sys (
        .I(clk_mmcm_out),
        .O(clk_sys)
    );

    // ------------------------------------------------------------------
    // Reset de la placa
    //  1) Power-on reset: mantiene el sistema en reset los primeros ciclos
    //     después de cargar el bitstream.
    //  2) Sincronizador de dos flip-flops para el botón (entrada asíncrona).
    //  3) Antirrebote: el reset solo cambia si el botón se mantiene estable
    //     durante DEBOUNCE_MS milisegundos.
    //  4) El sistema queda en reset mientras el MMCM no esté enganchado
    //     (locked = 0), porque en ese intervalo el clock no es estable.
    // El clock nunca se compuerta: todo corre con clk_sys.
    // ------------------------------------------------------------------
    localparam integer DEBOUNCE_CYCLES = (SYS_CLK_FREQ / 1000) * DEBOUNCE_MS;
    localparam integer DB_WIDTH        = $clog2(DEBOUNCE_CYCLES + 1);

    reg [3:0] por_count = 4'd0;
    wire      por_active = (por_count != 4'hF);

    always @(posedge clk_sys) begin
        if (por_active)
            por_count <= por_count + 4'd1;
    end

    (* ASYNC_REG = "TRUE" *) reg btn_meta = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg btn_sync = 1'b0;

    (* ASYNC_REG = "TRUE" *) reg locked_meta = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg locked_sync = 1'b0;

    always @(posedge clk_sys) begin
        btn_meta    <= reset;
        btn_sync    <= btn_meta;
        locked_meta <= clk_locked;
        locked_sync <= locked_meta;
    end

    reg                btn_stable = 1'b0;
    reg [DB_WIDTH-1:0] db_count   = {DB_WIDTH{1'b0}};

    always @(posedge clk_sys) begin
        if (btn_sync == btn_stable) begin
            db_count <= {DB_WIDTH{1'b0}};
        end else if (db_count == DEBOUNCE_CYCLES) begin
            btn_stable <= btn_sync;
            db_count   <= {DB_WIDTH{1'b0}};
        end else begin
            db_count <= db_count + 1'b1;
        end
    end

    // Reset registrado para que salga de un flip-flop y no de lógica.
    reg system_reset = 1'b1;
    always @(posedge clk_sys) begin
        system_reset <= por_active | btn_stable | !locked_sync;
    end

    // ------------------------------------------------------------------
    // Sistema completo (UART + Debug Unit + pipeline RISC-V)
    // ------------------------------------------------------------------
    riscv_uart_top #(
        .CLK_FREQ(SYS_CLK_FREQ),
        .BAUD_RATE(BAUD_RATE)
    ) system_inst (
        .clk(clk_sys),
        .reset(system_reset),
        .uart_rx_pin(rx),
        .uart_tx_pin(tx),
        .status_leds(leds),
        .debug_pc(),
        .debug_halted(),
        .debug_pipeline_empty(),
        .debug_program_done(),
        .system_busy()
    );

endmodule
