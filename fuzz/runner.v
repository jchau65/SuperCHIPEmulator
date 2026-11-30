// Runner for the CPU (src/cpu.v) to execute programs and record the FSM state at every step of the way

`timescale 1ns/1ps

module runner;
  reg        tick_fsm      = 1'b0;
  reg        tick_en_instr = 1'b0;
  reg        tick_en_60hz  = 1'b0;
  reg        reset         = 1'b0;
  reg        sys_reset     = 1'b0;

  reg  [15:0]keeb      = 16'h0000;
  reg   [3:0]keeb_last =  4'bxxxx;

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


  CPU cpu(.tick_fsm, .tick_en_instr, .tick_en_60hz, .reset, .sys_reset, .keeb, .keeb_last, .rand_src, .tone, .mem_addr, .mem_read_data, .mem_write_data, .mem_write_en, .gfx_start, .gfx_cmd, .gfx_x, .gfx_y, .gfx_n, .gfx_i, .gfx_plane, .hires, .gfx_busy, .gfx_collision, .audio_pitch, .audio_pattern, .dbg_pc, .dbg_opcode, .halted, .bad_opcode);

  initial begin
    $dumpfile("run.vcd");
    $dumpvars(2, runner);
  end
endmodule
