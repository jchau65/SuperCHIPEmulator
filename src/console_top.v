// console_top.v (AI-GENERATED)
// Top level of the EC311 CHIP-8 / XO-CHIP console on the Nexys A7.
// (Formerly chip8_top.v -- renamed so the name still fits if we fall back to CHIP-8.)
//
// Besides wiring every module together, this file owns the "glue" logic:
//   - reset: synchronize + debounce CPU_RESETN -> sys_rst_n,
//            and cpu_rst_n = sys_rst_n & load_done
//   - clocking (clk_gen.v): everything runs on the 100 MHz clock EXCEPT the CPU,
//            which is clocked by tick_fsm (1 MHz). clk_gen also makes
//            tick_en_instr (instructions per 60 Hz frame) and tick_en_60hz (timers).
//   - rand: free-running 16-bit LFSR
//   - switches -> game_sel / palette_sel / speed, status -> LEDs
//
// Switches (all 2-FF synchronized, since they're asynchronous to clk):
//   SW[2:0]  game select (read by sd_bootloader when reset is released)
//   SW[4:3]  palette select
//   SW[6:5]  CPU speed in instructions per frame (60 frames/s):
//            00 = whatever the ROM loader says (default 20), 01 = 30, 10 = 200, 11 = 1000
//
// Reset polarity: the spec uses active-low rst_n. The CPU, gfx_engine, vga_sync,
// ps2_keypad and audio use an active-high reset, so they get the inverted signal here.
//
// Memory path: SD card -> spi_master -> sd_controller -> sd_bootloader -> RAM (port A)
// until load_done, then the CPU owns RAM port A. gfx_engine reads sprites on port B.
// With BOOT_FROM_SD = 0 the SD modules are left out, BUILTIN_ROM is preloaded into RAM,
// and load_done rises one clock after reset is released.
//
// Reset convention (every reset in the design is synchronous):
//   CPU_RESETN (button, active low) -> sync + debounce -> sys_rst_n (active low)
//   cpu_rst_n = sys_rst_n & load_done: holds the CPU, graphics and audio in reset while loading
//   Modules with an active-low port (sys_rst_n): clk_gen, RAM, sd_bootloader, sd_controller, spi_master
//   Modules with an active-high port (rst / reset / sys_reset): CPU, gfx_engine, audio, ps2_keypad,
//     vga_sync -- these get ~sys_rst_n or ~cpu_rst_n below.
//   No reset: framebuffer, video_out, seg7_debug (power-up values come from initializers / BRAM init)

`timescale 1ns / 1ps

module console_top #(
    parameter CLK_HZ          = 100_000_000,
    parameter DEBOUNCE_CYCLES = 1_000_000,     // 10 ms: button must be released this long
    // 1 = load the ROM picked by SW[2:0] from the SD card (sd_bootloader)
    // 0 = skip the SD card and run BUILTIN_ROM, baked into RAM at 0x200 (board bring-up)
    parameter BOOT_FROM_SD    = 0,
    parameter BUILTIN_ROM     = "demo_rom.mem"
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
    output wire [15:0] LED,
    // microSD slot, SPI mode
    output wire        SD_RESET,       // slot power, active low (held at 0 = powered)
    output wire        SD_SCK,         // SPI clock
    output wire        SD_CMD,         // SPI MOSI
    input  wire        SD_DAT0,        // SPI MISO
    output wire        SD_DAT3         // SPI chip select, active low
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

    // CPU clock + instruction/timer enables
    wire [15:0] loader_ipf;                // instructions per frame chosen by sd_bootloader
    wire [15:0] ipf =
        (speed_sel == 2'd0) ? loader_ipf :
        (speed_sel == 2'd1) ? 16'd30     :
        (speed_sel == 2'd2) ? 16'd200    :
                              16'd1000;
    wire tick_fsm, tick_en_instr, tick_60hz, cpu_fetch;

    clk_gen #(.CLK_HZ(CLK_HZ)) u_clk_gen (
        .clk(clk), .sys_rst_n(sys_rst_n), .load_done(load_done),
        .rom_ipf(ipf), .cpu_fetch(cpu_fetch),
        .tick_fsm(tick_fsm), .tick_en_instr(tick_en_instr), .tick_en_60hz(tick_60hz)
    );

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
    // The CPU samples rand on tick_fsm's rising edge, so only update the copy it
    // sees while tick_fsm is high: it is then stable when tick_fsm rises.
    reg [7:0] rand_num = 8'h00;            // "rand" is a SystemVerilog keyword, so the spec name had to change
    always @(posedge clk)
        if (tick_fsm)
            rand_num <= lfsr[7:0];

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

    // SD loader -> memory
    wire        load_we;
    wire [15:0] load_addr;
    wire [7:0]  load_data;

    // sd_bootloader <-> sd_controller <-> spi_master
    wire        card_ready, sd_read_start, sector_busy, data_byte_en, sector_done;
    wire [31:0] target_lba;
    wire [9:0]  data_byte_idx;
    wire [7:0]  data_byte;
    wire        spi_init_mode, spi_start, spi_busy;
    wire [7:0]  spi_tx_byte, spi_rx_byte;

    // CPU -> graphics
    wire        gfx_start, hires, gfx_busy, gfx_collision;
    wire [2:0]  gfx_cmd;
    wire [7:0]  gfx_x, gfx_y;
    wire [3:0]  gfx_n;
    wire [15:0] gfx_i;
    wire [1:0]  gfx_plane;

    // CPU -> audio / debug / status
    wire [7:0]   audio_pitch;
    wire [7:0]   audio_bytes [15:0];       // the CPU keeps the pattern as 16 bytes
    wire [127:0] audio_pattern;            // audio.v wants it flat, first byte in bits 127:120
    wire         sound_on;
    wire [15:0]  dbg_pc, dbg_opcode;
    wire         halted, bad_opcode;

    genvar ab;
    generate
        for (ab = 0; ab < 16; ab = ab + 1) begin : g_audio_pack
            assign audio_pattern[127 - 8*ab -: 8] = audio_bytes[ab];
        end
    endgenerate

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

    CPU u_cpu (
        .tick_fsm(tick_fsm), .tick_en_instr(tick_en_instr), .tick_en_60hz(tick_60hz),
        .reset(~cpu_rst_n), .sys_reset(~sys_rst_n),
        .keeb(keeb), .keeb_last(keeb_last), .rand_src(rand_num), .tone(sound_on),
        .mem_addr(cpu_mem_addr), .mem_read_data(cpu_mem_rdata),
        .mem_write_data(cpu_mem_wdata), .mem_write_en(cpu_mem_we),
        .gfx_start(gfx_start), .gfx_cmd(gfx_cmd), .gfx_x(gfx_x), .gfx_y(gfx_y),
        .gfx_n(gfx_n), .gfx_i(gfx_i), .gfx_plane(gfx_plane), .hires(hires),
        .gfx_busy(gfx_busy), .gfx_collision(gfx_collision),
        .audio_pitch(audio_pitch), .audio_pattern(audio_bytes),
        .dbg_pc(dbg_pc), .dbg_opcode(dbg_opcode),
        .halted(halted), .bad_opcode(bad_opcode), .dbg_cycle_done(cpu_fetch),
        // register/stack dumps are for the fuzz runner only
        .dbg_regs(), .dbg_saved_regs(), .dbg_i(), .dbg_sp(), .dbg_stack(),
        .dbg_tmdelay_val(), .dbg_tmsound_val()
    );

    RAM #(.ROM_FILE(BOOT_FROM_SD ? "" : BUILTIN_ROM)) u_ram (
        .clk(clk), .sys_rst_n(sys_rst_n), .load_done(load_done),
        .load_we(load_we), .load_addr(load_addr), .load_data(load_data),
        .cpu_addr(cpu_mem_addr), .cpu_write_data(cpu_mem_wdata),
        .cpu_write_en(cpu_mem_we), .cpu_read_data(cpu_mem_rdata),
        .gfx_addr(gfx_mem_addr), .gfx_read_data(gfx_mem_rdata)
    );

    generate
        if (BOOT_FROM_SD) begin : g_sd_boot
        sd_bootloader u_loader (
            .clk(clk), .sys_rst_n(sys_rst_n), .game_sel(game_sel), .load_done(load_done),
            .rom_colors(),                     // per-ROM palette: not used yet, video_out has fixed palettes
            .rom_ipf(loader_ipf), .rom_extra_flags(),
            .load_we(load_we), .load_addr(load_addr), .load_data(load_data),
            .card_ready(card_ready), .read_start(sd_read_start), .target_lba(target_lba),
            .sector_busy(sector_busy), .data_byte_en(data_byte_en),
            .data_byte_idx(data_byte_idx), .data_byte(data_byte), .sector_done(sector_done)
        );

        sd_controller u_sd (
            .clk(clk), .sys_rst_n(sys_rst_n), .card_ready(card_ready),
            .read_start(sd_read_start), .target_lba(target_lba),
            .sector_busy(sector_busy), .data_byte_en(data_byte_en),
            .data_byte_idx(data_byte_idx), .data_byte(data_byte), .sector_done(sector_done),
            .init_mode(spi_init_mode), .spi_start(spi_start), .spi_tx_byte(spi_tx_byte),
            .spi_busy(spi_busy), .spi_rx_byte(spi_rx_byte),
            .sd_cs_n(SD_DAT3), .sd_reset(SD_RESET)
        );

        spi_master u_spi (
            .clk(clk), .sys_rst_n(sys_rst_n), .init_mode(spi_init_mode),
            .tx_start(spi_start), .tx_byte(spi_tx_byte),
            .busy(spi_busy), .byte_done(), .rx_byte(spi_rx_byte),
            .sd_sclk(SD_SCK), .sd_mosi(SD_CMD), .sd_miso(SD_DAT0)
        );
        end else begin : g_builtin_rom
            // no SD card: the ROM is already in RAM, so "loading" is done as soon as reset is released
            reg builtin_done = 1'b0;
            always @(posedge clk)
                builtin_done <= sys_rst_n;
            assign load_done  = builtin_done;
            assign load_we    = 1'b0;
            assign load_addr  = 16'h0000;
            assign load_data  = 8'h00;
            assign loader_ipf = 16'd20;      // standard CHIP-8 speed; SW[6:5] can override
            assign card_ready = 1'b0;
            // park the SD slot: powered off, deselected
            assign SD_RESET = 1'b1;
            assign SD_SCK   = 1'b0;
            assign SD_CMD   = 1'b1;
            assign SD_DAT3  = 1'b1;
        end
    endgenerate

    gfx_engine u_gfx (
        .clk(clk), .rst(~cpu_rst_n),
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
        .clk(clk), .rst(~sys_rst_n), .pix_en(pix_en),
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
    assign LED = {10'b0, card_ready, bad_opcode, halted, sound_on, hires, load_done};

endmodule
