// console_top.v (AI-GENERATED)
// Top level of the EC311 CHIP-8 / XO-CHIP console on the Nexys A7.
// (Formerly chip8_top.v -- renamed so the name still fits if we fall back to CHIP-8.)
//
// Besides wiring every module together, this file owns the "glue" logic:
//   - reset: synchronize + debounce CPU_RESETN -> sys_rst_n,
//            and cpu_rst_n = sys_rst_n & load_done
//   - enable pulses (all one clk cycle wide, everything runs on the 100 MHz clock):
//       pix_en        25 MHz pixel rate for VGA (1 cycle in 4)
//       tick_fsm      CPU FSM step enable (tied high: the FSM steps every clock)
//       tick_en_instr CPU instruction rate, selectable with SW[6:5]
//       tick_60hz     timer rate, 60 Hz
//   - rand: free-running 16-bit LFSR
//   - switches -> game_sel / palette_sel / speed, status -> LEDs
//
// Switches (all 2-FF synchronized, since they're asynchronous to clk):
//   SW[2:0]  game select (read by mem.v once, when reset is released)
//   SW[4:3]  palette select
//   SW[6:5]  CPU speed: 00 = 500, 01 = 1000, 10 = 10,000, 11 = 60,000 instr/s
//
// Reset polarity: the spec uses active-low rst_n. ps2_keypad and audio use an
// active-high rst, so they get the inverted signal here.

`timescale 1ns / 1ps

module console_top #(
    parameter CLK_HZ          = 100_000_000,
    parameter DEBOUNCE_CYCLES = 1_000_000      // 10 ms: button must be released this long
) (
    input  wire        CLK100MHZ,
    input  wire        CPU_RESETN,     // red reset button, active low
    input  wire [15:0] SW,
    input  wire        PS2_CLK,
    input  wire        PS2_DATA,
    output wire [3:0]  VGA_R,
    output wire [3:0]  VGA_G,
    output wire [3:0]  VGA_B,
    output wire        VGA_HS,
    output wire        VGA_VS,
    inout  wire        AUD_PWM,        // open-drain: 0 or Z only
    output wire        AUD_SD,         // audio amp enable (not in the original spec's port list)
    output wire [6:0]  SEG,
    output wire        DP,
    output wire [7:0]  AN,
    output wire [15:0] LED
);

    wire clk = CLK100MHZ;

    // =================================================================
    // Reset: synchronize, then debounce
    // =================================================================
    // Assert immediately when the button is pressed; release only after the
    // button has read "not pressed" for DEBOUNCE_CYCLES in a row. Bounces on
    // release just restart the count, so sys_rst_n rises exactly once.
    // The counter starts at 0, so the system also comes up in reset for
    // 10 ms after the FPGA is programmed (a free power-on reset).
    reg [1:0] btn_sync = 2'b11;            // 1 = not pressed (the power-on reset comes from
                                           // sys_rst_n and db_cnt starting at 0, below)
    always @(posedge clk)
        btn_sync <= {btn_sync[0], CPU_RESETN};
    wire btn_released = btn_sync[1];       // 1 = button not pressed

    reg [$clog2(DEBOUNCE_CYCLES+1)-1:0] db_cnt = 0;
    reg sys_rst_n = 1'b0;
    always @(posedge clk) begin
        if (!btn_released) begin
            db_cnt    <= 0;
            sys_rst_n <= 1'b0;             // assert right away
        end else if (db_cnt == DEBOUNCE_CYCLES - 1) begin
            sys_rst_n <= 1'b1;             // stable long enough: release
        end else begin
            db_cnt <= db_cnt + 1'b1;
        end
    end

    wire load_done;
    wire cpu_rst_n = sys_rst_n & load_done;

    // =================================================================
    // Switch synchronizers
    // =================================================================
    reg [15:0] sw_meta = 16'h0000, sw_s = 16'h0000;
    always @(posedge clk) begin
        sw_meta <= SW;
        sw_s    <= sw_meta;
    end
    wire [2:0] game_sel    = sw_s[2:0];
    wire [1:0] palette_sel = sw_s[4:3];
    wire [1:0] speed_sel   = sw_s[6:5];

    // =================================================================
    // Enable pulses
    // =================================================================
    // pix_en: 1 cycle in 4 -> 25 MHz
    reg [1:0] pix_cnt = 2'd0;
    reg       pix_en  = 1'b0;
    always @(posedge clk) begin
        pix_cnt <= pix_cnt + 2'd1;
        pix_en  <= (pix_cnt == 2'd3);
    end

    // tick_fsm: the CPU FSM steps every clock; tick_en_instr sets the game speed
    wire tick_fsm = 1'b1;

    // tick_en_instr: period depends on SW[6:5]
    // (continuous assign, NOT always @(*): an always @(*) block only runs when
    // one of its inputs changes. speed_sel starts at 0 and may never change in
    // simulation, so the block would never run and instr_limit would stay X.
    // Hardware wouldn't care, but the simulation would hang.)
    wire [17:0] instr_limit =
        (speed_sel == 2'd0) ? CLK_HZ / 500   - 1 :    // 199,999
        (speed_sel == 2'd1) ? CLK_HZ / 1000  - 1 :    //  99,999
        (speed_sel == 2'd2) ? CLK_HZ / 10000 - 1 :    //   9,999
                              CLK_HZ / 60000 - 1;     //   1,665 (~60,024/s)
    reg [17:0] instr_cnt = 0;
    reg        tick_en_instr = 1'b0;
    always @(posedge clk) begin
        // ">=" not "==": if the speed switch drops the limit below the current
        // count, "==" would never match and the CPU would stall for 2^18 cycles
        if (instr_cnt >= instr_limit) begin
            instr_cnt     <= 0;
            tick_en_instr <= 1'b1;
        end else begin
            instr_cnt     <= instr_cnt + 1'b1;
            tick_en_instr <= 1'b0;
        end
    end

    // tick_60hz: 100 MHz / 60 = 1,666,666.67 -> 1,666,667 cycles (59.99998 Hz)
    localparam TICK60_LIMIT = (CLK_HZ + 30) / 60 - 1;
    reg [20:0] t60_cnt = 0;
    reg        tick_60hz = 1'b0;
    always @(posedge clk) begin
        if (t60_cnt == TICK60_LIMIT) begin
            t60_cnt   <= 0;
            tick_60hz <= 1'b1;
        end else begin
            t60_cnt   <= t60_cnt + 1'b1;
            tick_60hz <= 1'b0;
        end
    end

    // =================================================================
    // rand: 16-bit Galois LFSR, x^16 + x^14 + x^13 + x^11 + 1
    // =================================================================
    // Steps every clock and never resets, so the value the CPU sees depends on
    // exactly when (to the 10 ns) the player's inputs land -- random in practice.
    // Period is 65,535 (every non-zero state); it can never get stuck at 0
    // because it starts non-zero and the feedback keeps it non-zero.
    reg [15:0] lfsr = 16'hACE1;
    always @(posedge clk)
        lfsr <= lfsr[0] ? (lfsr >> 1) ^ 16'hB400 : (lfsr >> 1);
    wire [7:0] rand_num = lfsr[7:0];   // "rand" is a SystemVerilog keyword, so the spec name had to change

    // =================================================================
    // Module wiring
    // =================================================================
    // keyboard
    wire [15:0] keeb;
    wire [3:0]  keeb_last;

    // CPU <-> memory
    wire [15:0] cpu_mem_addr;
    wire [7:0]  cpu_mem_rdata, cpu_mem_wdata;
    wire        cpu_mem_we;

    // CPU -> graphics
    wire        gfx_start, hires, gfx_busy, gfx_collision;
    wire [2:0]  gfx_cmd;
    wire [7:0]  gfx_x, gfx_y;
    wire [3:0]  gfx_n;
    wire [15:0] gfx_i;
    wire [1:0]  gfx_plane;

    // CPU -> audio / debug / status
    wire [7:0]   audio_pitch;
    wire [127:0] audio_pattern;
    wire         sound_on;
    wire [15:0]  dbg_pc, dbg_opcode;
    wire         halted, bad_opcode;

    // graphics <-> memory / framebuffer
    wire [15:0] gfx_mem_addr;
    wire [7:0]  gfx_mem_rdata;
    wire [12:0] fb_draw_addr, fb_scan_addr;
    wire [1:0]  fb_draw_we, fb_draw_wdata, fb_draw_rdata, fb_scan_rdata;

    // VGA
    wire [9:0] hcount, vcount;
    wire       video_on, hsync_n, vsync_n;

    ps2_keypad u_keypad (
        .clk(clk), .rst(~sys_rst_n),
        .ps2_clk(PS2_CLK), .ps2_data(PS2_DATA),
        .keeb(keeb), .keeb_last(keeb_last)
    );

    cpu_core u_cpu (
        .clk(clk), .rst_n(cpu_rst_n), .sys_rst_n(sys_rst_n),
        .tick_fsm(tick_fsm), .tick_en_instr(tick_en_instr), .tick_en_60hz(tick_60hz),
        .keeb(keeb), .keeb_last(keeb_last), .rand_num(rand_num),
        .mem_addr(cpu_mem_addr), .mem_read_data(cpu_mem_rdata),
        .mem_write_data(cpu_mem_wdata), .mem_write_en(cpu_mem_we),
        .gfx_start(gfx_start), .gfx_cmd(gfx_cmd), .gfx_x(gfx_x), .gfx_y(gfx_y),
        .gfx_n(gfx_n), .gfx_i(gfx_i), .gfx_plane(gfx_plane), .hires(hires),
        .gfx_busy(gfx_busy), .gfx_collision(gfx_collision),
        .audio_pitch(audio_pitch), .audio_pattern(audio_pattern),
        .sound_on(sound_on),           // NEW: timers.v lives inside cpu_core
        .dbg_pc(dbg_pc), .dbg_opcode(dbg_opcode),
        .halted(halted), .bad_opcode(bad_opcode)
    );

    mem u_mem (
        .clk(clk), .sys_rst_n(sys_rst_n), .game_sel(game_sel), .load_done(load_done),
        .cpu_addr(cpu_mem_addr), .cpu_write_data(cpu_mem_wdata),
        .cpu_write_en(cpu_mem_we), .cpu_read_data(cpu_mem_rdata),
        .gfx_addr(gfx_mem_addr), .gfx_read_data(gfx_mem_rdata)
    );

    gfx_engine u_gfx (
        .clk(clk), .rst_n(cpu_rst_n),
        .start(gfx_start), .cmd(gfx_cmd), .x(gfx_x), .y(gfx_y), .n(gfx_n),
        .i_addr(gfx_i), .hires(hires), .plane(gfx_plane),
        .busy(gfx_busy), .collision(gfx_collision),
        .mem_addr(gfx_mem_addr), .mem_read_data(gfx_mem_rdata),
        .fb_addr(fb_draw_addr), .fb_write_en(fb_draw_we),
        .fb_write_data(fb_draw_wdata), .fb_read_data(fb_draw_rdata)
    );

    framebuffer u_fb (
        .clk(clk),
        .draw_addr(fb_draw_addr), .draw_write_en(fb_draw_we),
        .draw_write_data(fb_draw_wdata), .draw_read_data(fb_draw_rdata),
        .scan_addr(fb_scan_addr), .scan_read_data(fb_scan_rdata)
    );

    vga_sync u_vga_sync (
        .clk(clk), .rst_n(sys_rst_n), .pix_en(pix_en),
        .hcount(hcount), .vcount(vcount), .video_on(video_on),
        .hsync_n(hsync_n), .vsync_n(vsync_n)
    );

    video_out u_video (
        .clk(clk), .pix_en(pix_en),
        .hcount(hcount), .vcount(vcount), .video_on(video_on),
        .hsync_n(hsync_n), .vsync_n(vsync_n),
        .fb_addr(fb_scan_addr), .fb_pixel(fb_scan_rdata),
        .palette_sel(palette_sel),
        .vga_r(VGA_R), .vga_g(VGA_G), .vga_b(VGA_B),
        .vga_hs(VGA_HS), .vga_vs(VGA_VS)
    );

    audio u_audio (
        .clk(clk), .rst(~cpu_rst_n),
        .tone(sound_on), .audio_pitch(audio_pitch), .audio_pattern(audio_pattern),
        .aud_pwm(AUD_PWM), .aud_sd(AUD_SD)
    );

    seg7_debug u_seg7 (
        .clk(clk), .pc(dbg_pc), .opcode(dbg_opcode),
        .seg(SEG), .dp(DP), .an(AN)
    );

    // =================================================================
    // Status LEDs
    // =================================================================
    assign LED = {11'b0, bad_opcode, halted, sound_on, hires, load_done};

endmodule
