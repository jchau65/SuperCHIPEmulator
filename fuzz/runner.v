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
  wire[127:0]audio_pattern;

  wire [15:0]dbg_pc;
  wire [15:0]dbg_opcode;
  wire       halted;
  wire       bad_opcode;
  wire       dbg_cycle_done;

  wire  [7:0]dbg_regs[15:0];
  wire  [7:0]dbg_saved_regs[15:0];
  wire [15:0]dbg_i;
  wire  [3:0]dbg_sp;
  wire [11:0]dbg_stack[15:0];
  wire  [7:0]dbg_tmdelay_val;
  wire  [7:0]dbg_tmsound_val;

  CPU cpu(.tick_fsm, .tick_en_instr, .tick_en_60hz, .reset, .sys_reset, .keeb, .keeb_last, .rand_src, .tone, .mem_addr, .mem_read_data, .mem_write_data, .mem_write_en, .gfx_start, .gfx_cmd, .gfx_x, .gfx_y, .gfx_n, .gfx_i, .gfx_plane, .hires, .gfx_busy, .gfx_collision, .audio_pitch, .audio_pattern, .dbg_pc, .dbg_opcode, .halted, .bad_opcode, .dbg_cycle_done, .dbg_regs, .dbg_saved_regs, .dbg_i, .dbg_sp, .dbg_stack, .dbg_tmdelay_val, .dbg_tmsound_val);

  localparam MAX_NUM_TICKS = 200000;
  integer tick_count = 0;

  localparam INSTRS_PER_TMTICK = 1000; // 1200Hz instructions for 20 cycles/frame 60Hz framerate
  integer tmtick_counter = 0;

  localparam TICKS_FOR_GPU = 5; // max # of cycles to wait for (ish) for a gpu op. actual # is randomized
  integer gpu_wait = 0;

  reg [7:0]mem[0:'hFFFF];

  reg [1:0]gmem[0:8192-1];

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
    // do not process an instruction and a clock at the same time - subcycles are not simulated
    if (tmtick_counter >= INSTRS_PER_TMTICK && dbg_cycle_done) begin
      $display("+tick_en_timers");
      tick_en_60hz = 1'b1;
      #1 tmtick_counter = 0;
    end else begin
      #1 tmtick_counter = tmtick_counter + 1;
      if (dbg_cycle_done) begin
        $display("+tick_en_instr");
        #1 tick_en_instr = 1'b1;
      end
    end
  endtask

  // report changes in inputs to the CPU
  task report_cpu_inputs;
    $display("+cpu_inputs tick_fsm=%h tick_en_instr=%h tick_en_60hz=%h reset=%h sys_reset=%h keeb=%h keeb_last=%h rand_src=%h mem_read_data=%h gfx_busy=%h gfx_collision=%h", tick_fsm, tick_en_instr, tick_en_60hz, reset, sys_reset, keeb, keeb_last, rand_src, mem_read_data, gfx_busy, gfx_collision);
  endtask

  // report outputs from the CPU
  task report_cpu_updates;
    $display("+cpu_updates tone=%h mem_addr=%h mem_write_data=%h mem_write_en=%h gfx_start=%h gfx_cmd=%h gfx_x=%h gfx_y=%h gfx_n=%h gfx_i=%h gfx_plane=%h hires=%h audio_pitch=%h", tone, mem_addr, mem_write_data, mem_write_en, gfx_start, gfx_cmd, gfx_x, gfx_y, gfx_n, gfx_i, gfx_plane, hires, audio_pitch);

    $display("+cpu_state pc=%h opcode=%h halted=%h bad_opcode=%h cycle_done=%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h r=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h s=,%h i=%h sp=%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h p=,%h tmdelay_val=%h tmsound_val=%h", dbg_pc, dbg_opcode, halted, bad_opcode, dbg_cycle_done, dbg_regs[0], dbg_regs[1], dbg_regs[2], dbg_regs[3], dbg_regs[4], dbg_regs[5], dbg_regs[6], dbg_regs[7], dbg_regs[8], dbg_regs[9], dbg_regs[10], dbg_regs[11], dbg_regs[12], dbg_regs[13], dbg_regs[14], dbg_regs[15], dbg_saved_regs[0], dbg_saved_regs[1], dbg_saved_regs[2], dbg_saved_regs[3], dbg_saved_regs[4], dbg_saved_regs[5], dbg_saved_regs[6], dbg_saved_regs[7], dbg_saved_regs[8], dbg_saved_regs[9], dbg_saved_regs[10], dbg_saved_regs[11], dbg_saved_regs[12], dbg_saved_regs[13], dbg_saved_regs[14], dbg_saved_regs[15], dbg_i, dbg_sp, dbg_stack[0], dbg_stack[1], dbg_stack[2], dbg_stack[3], dbg_stack[4], dbg_stack[5], dbg_stack[6], dbg_stack[7], dbg_stack[8], dbg_stack[9], dbg_stack[10], dbg_stack[11], dbg_stack[12], dbg_stack[13], dbg_stack[14], dbg_stack[15], dbg_tmdelay_val, dbg_tmsound_val);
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
    // update rand (only when not cycling, for the comparator to work)
    if (dbg_cycle_done) begin
      rand_src = $urandom()[7:0];
    end

    // update mem
    if (mem_write_en) begin
      mem[mem_addr] = mem_write_data;
    end
    mem_read_data = mem[mem_addr];

    // update gfx
    // if (gpu_wait != 0)
    //   gpu_wait = gpu_wait - 1;
    // else if (gfx_start) begin
    //   gpu_wait = $urandom_range(1, TICKS_FOR_GPU);
    //   gfx_busy = 1'b1;
    // end else
    //   gfx_busy = 1'b0;

    gfx_busy = 1'b0;

    row_size = hires ? 128 : 64;
    col_size = hires ? 64  : 32;

    if (gfx_start) begin
      // process GPU updates
      case (gfx_cmd)
        // 0 → CLEAR
        // TODO (CHECK) XO-CHIP also clears the screen when switching between lo-res and hi-res.
        3'd0: begin
          for (za=0;za<8192;za=za+1) begin
            gmem[za] = 2'd0;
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
                        gfx_collision = gfx_collision | (source & gmem[target][zl]);
                        gmem[target][zl] = gmem[target][zl] ^ source;
                    end
                end
                zi = zi + 32;
            end else begin
                // draw a Chip8 8xN sprite
                for (za=0;za<gfx_n;za=za+1) begin
                    for (zb=0;zb<8;zb=zb+1) begin
                        target = (({24'd0, gfx_x} + zb) % row_size) + (({24'd0, gfx_y} + za) % col_size) * row_size;
                        source = ((mem[{16'd0, zi} + za] >> (7 - zb)) & 1) != 0;
                        gfx_collision = gfx_collision | (source & gmem[target][zl]);
                        gmem[target][zl] = gmem[target][zl] ^ source;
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
              gmem[za][zl] = (za >= row_size * gfx_n) && gmem[za - (row_size * gfx_n)][zl];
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
                gmem[za + zb][zl] = (zb > 3) && gmem[za + zb - 4][zl];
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
                gmem[za + zb][zl] = (zb < row_size - 4) && gmem[za + zb + 4][zl];
          end
        end
        // 5 → SCROLL UP (XO-CHIP only)
        3'd5: begin
          // scroll up n pixels
          for (zl=0;zl<2;zl=zl+1) begin
            if (~gfx_plane[zl])
              continue;
            for (za=0;za<8192;za=za+1)
              gmem[za][zl] = (za < 8192 - (row_size * gfx_n)) && gmem[za + (row_size * gfx_n)][zl];
          end
        end
        default;
      endcase
    end
  endtask

  integer z = 0;
  integer fd;
  integer nread;
  reg [7:0]in;
  initial begin
    $display("--- loading memory");

    for (za=0;za<='hFFFF;za=za+1) begin
      mem[za] = 8'b0;
    end

    for (za=0;za<8192;za=za+1) begin
      gmem[za] = 2'd0;
    end

    for (z=0;z<'h50;z=z+1)
      mem[z] = small_font[z];

    for (z=0;z<'hA0;z=z+1)
      mem[z+'h50] = large_font[z];

    fd = $fopen("roms/current.ch8", "rb");
    if (fd == 0) begin
      $display("failed to load ROM, $fopen returned %d", fd);
      $finish;
    end
    z = 'h200;
    while (!$feof(fd)) begin
      nread = $fread(in, fd);
      mem[z] = in;
      z = z + 1;
    end
    mem[z - 1] = 8'd0; // idk why but the last byte is duplicated...
    $fclose(fd);

    $display("--- resetting");

    init_external();
    reset_cpu();
    step_external();
    report_cpu_inputs();

    $display("+reset");

    report_cpu_updates();

    $display("+mem %p", mem);

    while (!halted && (tick_count < MAX_NUM_TICKS)) begin
      $display("--- cycle");
      update_clocks();
      report_cpu_inputs();
      $display("+clock_fsm");
      tick();
      report_cpu_updates();
      step_external();
      // if (tick_count >= 50000 && tick_count < 51000) begin
      //   keeb[3] = 1'b1;
      //   keeb_last = 4'd3;
      // end
      // if (tick_count >= 52000) begin
      //   keeb[3] = 1'b0;
      // end
    end

    #10 $finish;
  end
endmodule
