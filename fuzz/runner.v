// Runner for the CPU (src/cpu.v) to execute programs and record the FSM state at every step of the way

`timescale 1ns/1ps

module runner;
  localparam logic [7:0]small_font[0:'h4F] = {
    8'hF0, 8'h90, 8'h90, 8'h90, 8'hF0, // 0
    8'h20, 8'h60, 8'h20, 8'h20, 8'h70, // 1
    8'hF0, 8'h10, 8'hF0, 8'h80, 8'hF0, // 2
    8'hF0, 8'h10, 8'hF0, 8'h10, 8'hF0, // 3
    8'h90, 8'h90, 8'hF0, 8'h10, 8'h10, // 4
    8'hF0, 8'h80, 8'hF0, 8'h10, 8'hF0, // 5
    8'hF0, 8'h80, 8'hF0, 8'h90, 8'hF0, // 6
    8'hF0, 8'h10, 8'h20, 8'h40, 8'h40, // 7
    8'hF0, 8'h90, 8'hF0, 8'h90, 8'hF0, // 8
    8'hF0, 8'h90, 8'hF0, 8'h10, 8'hF0, // 9
    8'hF0, 8'h90, 8'hF0, 8'h90, 8'h90, // A
    8'hE0, 8'h90, 8'hE0, 8'h90, 8'hE0, // B
    8'hF0, 8'h80, 8'h80, 8'h80, 8'hF0, // C
    8'hE0, 8'h90, 8'h90, 8'h90, 8'hE0, // D
    8'hF0, 8'h80, 8'hF0, 8'h80, 8'hF0, // E
    8'hF0, 8'h80, 8'hF0, 8'h80, 8'h80  // F
  };

  localparam logic [7:0]large_font[0:'h9F] = {
    8'hFF, 8'hFF, 8'hC3, 8'hC3, 8'hC3, 8'hC3, 8'hC3, 8'hC3, 8'hFF, 8'hFF, // 0
    8'h18, 8'h78, 8'h78, 8'h18, 8'h18, 8'h18, 8'h18, 8'h18, 8'hFF, 8'hFF, // 1
    8'hFF, 8'hFF, 8'h03, 8'h03, 8'hFF, 8'hFF, 8'hC0, 8'hC0, 8'hFF, 8'hFF, // 2
    8'hFF, 8'hFF, 8'h03, 8'h03, 8'hFF, 8'hFF, 8'h03, 8'h03, 8'hFF, 8'hFF, // 3
    8'hC3, 8'hC3, 8'hC3, 8'hC3, 8'hFF, 8'hFF, 8'h03, 8'h03, 8'h03, 8'h03, // 4
    8'hFF, 8'hFF, 8'hC0, 8'hC0, 8'hFF, 8'hFF, 8'h03, 8'h03, 8'hFF, 8'hFF, // 5
    8'hFF, 8'hFF, 8'hC0, 8'hC0, 8'hFF, 8'hFF, 8'hC3, 8'hC3, 8'hFF, 8'hFF, // 6
    8'hFF, 8'hFF, 8'h03, 8'h03, 8'h06, 8'h0C, 8'h18, 8'h18, 8'h18, 8'h18, // 7
    8'hFF, 8'hFF, 8'hC3, 8'hC3, 8'hFF, 8'hFF, 8'hC3, 8'hC3, 8'hFF, 8'hFF, // 8
    8'hFF, 8'hFF, 8'hC3, 8'hC3, 8'hFF, 8'hFF, 8'h03, 8'h03, 8'hFF, 8'hFF, // 9
    8'h7E, 8'hFF, 8'hC3, 8'hC3, 8'hC3, 8'hFF, 8'hFF, 8'hC3, 8'hC3, 8'hC3, // A
    8'hFC, 8'hFC, 8'hC3, 8'hC3, 8'hFC, 8'hFC, 8'hC3, 8'hC3, 8'hFC, 8'hFC, // B
    8'h3C, 8'hFF, 8'hC3, 8'hC0, 8'hC0, 8'hC0, 8'hC0, 8'hC3, 8'hFF, 8'h3C, // C
    8'hFC, 8'hFE, 8'hC3, 8'hC3, 8'hC3, 8'hC3, 8'hC3, 8'hC3, 8'hFE, 8'hFC, // D
    8'hFF, 8'hFF, 8'hC0, 8'hC0, 8'hFF, 8'hFF, 8'hC0, 8'hC0, 8'hFF, 8'hFF, // E
    8'hFF, 8'hFF, 8'hC0, 8'hC0, 8'hFF, 8'hFF, 8'hC0, 8'hC0, 8'hC0, 8'hC0  // F
  };

  reg        tick_fsm      = 1'b0;
  reg        tick_en_instr = 1'b0;
  reg        tick_en_60hz  = 1'b0;
  reg        reset         = 1'b0;
  reg        sys_reset     = 1'b0;

  // keyboard not in use for now
  reg  [15:0]keeb      = 16'h0000;
  reg   [3:0]keeb_last =  4'b0000;

  reg   [7:0]rand_src = 8'h00;

  wire       tone;

  wire [15:0]mem_addr;
  reg   [7:0]mem_read_data = 8'hFA;
  wire  [7:0]mem_write_data;
  wire       mem_write_en;

  wire       gfx_start;
  wire  [2:0]gfx_cmd;
  wire  [7:0]gfx_x,gfx_y;
  wire  [3:0]gfx_n;
  wire [15:0]gfx_i;
  wire  [1:0]gfx_plane;
  wire       hires;
  reg        gfx_busy      = 1'b0;
  reg        gfx_collision = 1'b0;

  wire  [7:0]audio_pitch;
  wire  [7:0]audio_pattern[15:0];

  wire [15:0]dbg_pc;
  wire [15:0]dbg_opcode;
  wire       halted;
  wire       bad_opcode;
  wire       dbg_cycle_done;

  CPU cpu(.tick_fsm, .tick_en_instr, .tick_en_60hz, .reset, .sys_reset, .keeb, .keeb_last, .rand_src, .tone, .mem_addr, .mem_read_data, .mem_write_data, .mem_write_en, .gfx_start, .gfx_cmd, .gfx_x, .gfx_y, .gfx_n, .gfx_i, .gfx_plane, .hires, .gfx_busy, .gfx_collision, .audio_pitch, .audio_pattern, .dbg_pc, .dbg_opcode, .halted, .bad_opcode, .dbg_cycle_done);

  localparam MAX_NUM_TICKS = 100;
  integer tick_count = 0;

  localparam INSTRS_PER_TMTICK = 20; // 1200Hz instructions for 20 cycles/frame 60Hz framerate
  integer tmtick_counter = 0;

  localparam TICKS_FOR_GPU = 5; // max # of cycles to wait for (ish) for a gpu op. actual # is randomized
  integer gpu_wait = 0;

  reg [7:0]mem[0:'hFFFE];

  reg gmem[0:8192-1][0:1];

  task tick;
    #1 tick_fsm = 1'b1;
    #1 tick_fsm = 1'b0;
    tick_count = tick_count + 1;
    tick_en_instr = 1'b0;
    tick_en_60hz = 1'b0;
  endtask

  // reset the CPU
  // make sure we give it enough cycles! (it should only need one rn)
  task reset_cpu;
    {reset, sys_reset} = 2'b11;
    tick();
    {reset, sys_reset} = 2'b00;
  endtask

  task update_clocks;
    if (dbg_cycle_done) begin
      $display("+tick_en_instr");
      #1 tick_en_instr = 1'b1;
    end

    if (tmtick_counter >= INSTRS_PER_TMTICK) begin
      $display("+tick_en_timers");
      tick_en_60hz = 1'b1;
      #1 tmtick_counter = 0;
    end else
      #1 tmtick_counter = tmtick_counter + 1;
  endtask

  // report changes in inputs to the CPU
  task report_cpu_inputs;
    $display("+cpu_inputs tick_fsm=%h tick_en_instr=%h tick_en_60hz=%h reset=%h sys_reset=%h keeb=%h keeb_last=%h rand_src=%h mem_read_data=%h gfx_busy=%h gfx_collision=%h", tick_fsm, tick_en_instr, tick_en_60hz, reset, sys_reset, keeb, keeb_last, rand_src, mem_read_data, gfx_busy, gfx_collision);
  endtask

  // report outputs from the CPU
  task report_cpu_updates;
    $display("+cpu_updates tone=%h mem_addr=%h mem_write_data=%h mem_write_en=%h gfx_start=%h gfx_cmd=%h gfx_x=%h gfx_y=%h gfx_n=%h gfx_i=%h gfx_plane=%h hires=%h audio_pitch=%h dbg_pc=%h dbg_opcode=%h halted=%h bad_opcode=%h dbg_cycle_done=%h", tone, mem_addr, mem_write_data, mem_write_en, gfx_start, gfx_cmd, gfx_x, gfx_y, gfx_n, gfx_i, gfx_plane, hires, audio_pitch, dbg_pc, dbg_opcode, halted, bad_opcode, dbg_cycle_done);
  endtask

  task init_external;
    rand_src = $urandom()[7:0];
  endtask

  integer zl = 0;
  integer za = 0;
  integer zb = 0;
  reg [15:0]zi = 0;
  integer target = 0;
  reg source;
  integer row_size = 0;
  integer col_size = 0;

  // update everything in the "supporting hardware" for the CPU
  task step_external;
    // update rand
    rand_src = $urandom()[7:0];

    // update mem
    if (mem_write_en) begin
      mem[mem_addr] = mem_write_data;
    end
    mem_read_data = mem[mem_addr];

    // update gfx
    if (gpu_wait != 0)
      gpu_wait = gpu_wait - 1;
    else if (gfx_start) begin
      gpu_wait = $urandom_range(1, TICKS_FOR_GPU);
      gfx_busy = 1'b1;
    end

    row_size = hires ? 128 : 64;
    col_size = hires ? 64  : 32;

    if (gpu_wait == 1) begin
      // process GPU updates
      case (gfx_cmd)
        // 0 → CLEAR
        // TODO (CHECK) XO-CHIP also clears the screen when switching between lo-res and hi-res.
        3'd0: begin
          for (zl=0;zl<2;zl=zl+1)
            for (za=0;za<8192;za=za+1) begin
              gmem[zl][za] = 1'b0;
            end
        end
        // 1 → DRAW
        3'd1: begin
          gfx_collision = 1'b0;
          zi = gfx_i;
          for (zl=0;zl<2;zl=zl+1) begin
            if (~gfx_plane[zl])
              continue;
            if (gfx_n == 0) begin
                // draw a SuperChip 16x16 sprite
                for (za=0; za<16; za=za+1) begin
                    for (zb=0; zb<16; zb=zb+1) begin
                        target = (({24'd0, gfx_x} + zb) % row_size) + (({24'd0, gfx_y} + za) % col_size) * row_size;
                        source = ((mem[{16'd0, zi} + (za * 2) + (zb > 7)] >> (7 - (zb % 8))) & 1) != 0;
                        gfx_collision = gfx_collision | (source & gmem[zl][target]);
                        gmem[zl][target] = gmem[zl][target] ^ source;
                    end
                end
                zi = zi + 32;
            end else begin
                // draw a Chip8 8xN sprite
                for (za=0;za<gfx_n;za=za+1) begin
                    for (zb=0;zb<8;zb=zb+1) begin
                        target = (({24'd0, gfx_x} + zb) % row_size) + (({24'd0, gfx_y} + za) % col_size) * row_size;
                        source = ((mem[{16'd0, zi} + za] >> (7 - zb)) & 1) != 0;
                        gfx_collision = gfx_collision | (source & gmem[zl][target]);
                        gmem[zl][target] = gmem[zl][target] ^ source;
                    end
                end
                zi = zi + {12'd0, gfx_n};
            end
          end
        end
        // 2 → SCROLL DOWN
        3'd2: begin
          // scroll down n pixels
          for (zl=0;zl<2;zl=zl+1) begin
            if (~gfx_plane[zl])
              continue;
            for (za=8191;za>=0;za=za-1)
              gmem[zl][za] = (za >= row_size * gfx_n) && gmem[zl][za - (row_size * gfx_n)];
          end
        end
        // 3 → SCROLL RIGHT
        3'd3: begin
          // scroll right 4 pixels
          for (zl=0;zl<2;zl=zl+1) begin
            if (~gfx_plane[zl])
              continue;
            for (za=0;za<2;za=za+row_size)
              for (zb=row_size-1;zb>=0;zb=zb-1)
                gmem[zl][za + zb] = (zb > 3) && gmem[zl][za + zb - 4];
          end
        end
        // 4 → SCROLL LEFT
        3'd4: begin
          // scroll left 4 pixels
          for (zl=0;zl<2;zl=zl+1) begin
            if (~gfx_plane[zl])
              continue;
            for (za=0;za<2;za=za+row_size)
              for (zb=row_size-1;zb>=0;zb=zb-1)
                gmem[zl][za + zb] = (zb < row_size - 4) && gmem[zl][za + zb + 4];
          end
        end
        // 5 → SCROLL UP (XO-CHIP only)
        3'd5: begin
          // scroll up n pixels
          for (zl=0;zl<2;zl=zl+1) begin
            if (~gfx_plane[zl])
              continue;
            for (za=0;za<8192;za=za+1)
              gmem[zl][za] = (za < 8192 - (row_size * gfx_n)) && gmem[zl][za + (row_size * gfx_n)];
          end
        end
        default;
      endcase
      gfx_busy = 1'b0;
    end

    // wire       gfx_start;
    // wire  [2:0]gfx_cmd;
    // wire  [7:0]gfx_x,gfx_y;
    // wire  [3:0]gfx_n;
    // wire [15:0]gfx_i;
    // wire  [1:0]gfx_plane;
    // wire       hires;
    // reg        gfx_busy      = 1'b0;
    // reg        gfx_collision = 1'b0;
  endtask

  integer z = 0;
  integer fd;
  reg [7:0]in;
  initial begin
    $display("--- loading memory");

    for (zl=0;zl<2;zl=zl+1)
      for (za=0;za<8192;za=za+1) begin
        gmem[zl][za] = 1'b0;
      end

    for (z=0;z<'h50;z=z+1)
      mem[z] = small_font[z];

    for (z='h50;z<'h50+'hA0;z=z+1)
      mem[z] = large_font[z];

    z = 'h200;
    fd = $fopen("roms/3-corax+.ch8", "rb");
    if (fd == 0) begin
      $display("failed to load ROM, $fopen returned %d", fd);
      $finish;
    end
    while (!$feof(fd)) begin
      z = z + $fread(in, fd);
      mem[z] = in;
    end
    $fclose(fd);

    $display("--- resetting");

    reset_cpu();
    $display("+reset");

    init_external();

    report_cpu_inputs();
    report_cpu_updates();

    while (!halted && (tick_count < MAX_NUM_TICKS)) begin
      $display("--- cycle");
      update_clocks();
      report_cpu_inputs();
      $display("+clock_fsm");
      tick();
      report_cpu_updates();
      step_external();
    end

    #10 $finish;
  end
endmodule
