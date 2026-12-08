// CPU FSM for the CHIP-8
// http://devernay.free.fr/hacks/chip8/C8TECH10.HTM#0nnn
// https://github.com/mattmikolay/chip-8/wiki/CHIP%E2%80%908-Instruction-Set

`timescale 1ns/1ps

module CPU(
  // clocks and timing
  input        tick_fsm,      // the FSM advances by one step on rising edge
  input        tick_en_instr, // gate for CPU clock. enabled when the current tick should progress the CPU one cycle
  input        tick_en_60hz , // gate for the timers. enabled 60 times per second to decrement them
  // resets
  input        reset,     // CPU reset, hold through `tick_fsm` to reset everything EXCEPT the RPL flags
  input        sys_reset, // the global reset signal, resets everything INCLUDING the RPL flags
  // peripheral I/O
  input [15:0] keeb,      // keyboard state, one-hot (but more than one can be hot) encoding
  input  [3:0] keeb_last, // last key pressed, number encoding
  input  [7:0] rand_src,  // random number
  output       tone,      // indicate to the audio subsystem that it should play a tone
  // memory
  output reg [15:0] mem_addr,
  input       [7:0] mem_read_data,
  output reg  [7:0] mem_write_data,
  output reg        mem_write_en,
  // --- GFX ---
  // High for one cycle to start a command; all the graphics outputs below must already hold the right values. Only sent when ‘gfx_busy’ is 0.
  output reg gfx_start,
  // Picks the command for the graphics
  // 0 → CLEAR
  // XO-CHIP also clears the screen when switching between lo-res and hi-res.
  // 1 → DRAW
  // 2 → SCROLL DOWN
  // 3 → SCROLL RIGHT
  // 4 → SCROLL LEFT
  // 5 → SCROLL UP (XO-CHIP only)
  output reg [2:0] gfx_cmd,
  // Value of VX/VY label: which is where the sprite’s left edge goes
  output [7:0] gfx_x, gfx_y,
  // For DRAW: dictates how many rows tall the sprite is (1-15; 0 means a 16x16 sprite, 1-15 means N rows and 8 wide). This is how the original CHIP-8 sprite works
  // SUPER CHIP does 8x16 in lo-res mode when gfx_n is 0
  // For SCROLL DOWN/UP: dictates how many rows to scroll
  output reg [3:0] gfx_n,
  // Value of I: the memory address of the sprite’s first byte. 16 bits for XO-CHIP
  output [15:0] gfx_i,
  // Dictates which color layer(s) a command affects. Bit 0 = plane 1, bit 1 = plane 2.
  // SUPER-CHIP uses 1 plane, always 2’b01
  // XO-CHIP uses twice as many sprite bytes if both bits are set
  output [1:0] gfx_plane,
  // Dictates the current screen mode: 1 = 128 x 64, 0 = 64 x 32
  output reg hires,
  // 1 while the graphics engine is still working, used so that the graphics engine isn’t given a command while it is executing one. The CPU should wait until it is 0 before running the next instruction
  input gfx_busy,
  // After a DRAW, 1 if the spire turned off any pixel that was already on, else 0. The CPU copies it into VF so the game can detect hits
  input gfx_collision,
  // --- Audio! ---
  // How fast the sound pattern plays, which dictates the pitch. The rate is 4000 x 2^((pitch - 64)/48) bits per second, so 64 = 4000 bits per second.
  output reg [7:0] audio_pitch,
  // A 128-bit (16 bytes) waveform that the audio module plays one bit at a time while tone is 1.
  output reg [7:0]audio_pattern[15:0],
  // --- Debug Interface ---
  // The program counter. We can show this on the 7-segment display so we can see where the game is
  output [15:0] dbg_pc,
  // The instruction currently running, also can be shown on the 7-segment display for debugging purposes.
  output [15:0] dbg_opcode,
  // 1 after exiting. Forces the CPU to stop until reset.
  output reg halted,
  // Outputs a 1 if the CPU fetches a non-usable instruction. Forces the CPu to halt so the program counter and the opcode remain on the display, making debugging easier.
  output reg bad_opcode, // ❗ even if this is partially implemented, it wont catch everything and some invalid inputs will cause UB
  // outputs 1 when waiting for the next tick_en_instr
  output dbg_cycle_done,
  output [7:0]dbg_regs[15:0],
  output [7:0]dbg_saved_regs[15:0],
  output [15:0]dbg_i,
  output [3:0]dbg_sp,
  output [11:1]dbg_stack[15:0],
  output [7:0]dbg_tmdelay_val,
  output [7:0]dbg_tmsound_val 
);
  // --- RAM addressing ---
  // 0000-01FF: allocated for the "emulator". we shall use this for storing useful things
  //            >>000-04F: small font, 5 bytes/char  (preloaded by ram.v from font.mem)
  //            >>050-0EF: large font, 10 bytes/char (preloaded by ram.v from font.mem)
  //            >>0F0-1FF: <unallocated> (previously was going to be the stack, but no.)
  // 0200-0FFF: available to the program. the final 352 bytes of ram are reserved for
  //          "variables and display refresh". we ignore this.

  // --- EXTENDED MEMORY ---
  // 1000-FFFF: specified by the XO- extensions, this region is accessed by special instructions
  //            this region is *not* executable

  // --- General Vx registers V0-VF ---
  reg [7:0]regs[15:0];

  // --- Saved Registers --- 
  reg [7:0]saved_regs[15:0];

  // --- Program Counter and Index Register---
  // 12-bit for the typical 4096 bytes of RAM (does long jump even exist?)
  // NOTE: missing one bit because that bit is always zero 
  reg [11:1]pc;
  reg [15:0] i;

  wire [15:0] pc16;
  assign pc16 = {4'b0, pc, 1'b0};

  // --- THE STACK ---
  reg [11:1]stack[15:0];
  reg [3:0]sp; // this is the NUMBER OF ITEMS currently on the stack. stack_top @ sp-1

  // --- ALU ---
  // 6XKK => LOAD X<=KK
  // 7XKK => ADD X<=X+KK
  // 8XYO => ALU OPERATION Vx/Vf <= OP Vx Vy
  // cXKK => RNG Vx<=RAND&KK
  reg [7:0]alu_x;
  reg [7:0]alu_y;
  reg [3:0]alu_op;
  always @(*)
    casez (opcode)
      16'h6???: {alu_x, alu_y, alu_op} = {regs[x], kk, 4'h0}; // COPY   KK
      16'h7???: {alu_x, alu_y, alu_op} = {regs[x], kk, 4'h4}; // ADD VX+KK - does NOT set VF!!
      16'h8???: {alu_x, alu_y, alu_op} = {regs[x], regs[y], n}; // OP VX VY
      16'hC???: {alu_x, alu_y, alu_op} = {rand_src, kk, 4'h2}; // AND RAND&KK
      default:  {alu_x, alu_y, alu_op} = 20'd0;
    endcase
  wire [7:0]alu_result;
  wire      alu_flag;
  wire      alu_flag_set;
  CPU_ALU alu(
    .vx(alu_x),
    .vy(alu_y),
    .op(alu_op),
    .result(alu_result),
    .flag(alu_flag),
    .write_vf(alu_flag_set)
  );

  // --- Timers ---
  // Timers. when set to nonzero, they shall count down at a rate of 60Hz
  // WARNING: tm*_load must only be kept high through ONE CYCLE! failing to do this can cause problems

  // delay timer
  reg [7:0]dt;
  reg [7:0]st;
  assign tone = st > 8'h1;
  // reg tmdelay_load;
  // CPU_Timer tmdelay(
  //   .in(regs[x]),
  //   .clock(tick_fsm),
  //   .reset(reset || sys_reset),
  //   .decrement(tick_en_60hz),
  //   .load(tmdelay_load), // <-- only diff in input between the two timers
  //   .timer(tmdelay_val), .active()
  // );
  // // sound timer
  // reg tmsound_load;
  // CPU_Timer tmsound(
  //   .in(regs[x]),
  //   .clock(tick_fsm),
  //   .reset(reset || sys_reset),
  //   .decrement(tick_en_60hz),
  //   .load(tmsound_load), // <-- only diff in input between the two timers
  //   .timer(dbg_tmsound_val), .active(tone)
  // );

  // --- BCD ENCODER ---
  // as legally required
  wire [3:0]vx_as_bcd[2:0];
  BCD_ENCODER bcd(.binary(regs[x]), .decimal(vx_as_bcd));

  // --- STATE ---
  reg [5:0]state;
  // set to 1 when the next "opcode" read in is actually a 2-byte argument for the previous instruction
  // used only by XO-CHIP F000 load long
  reg fetch_large_argument;
  reg [15:0]opcode;

  wire [11:0] nnn;
  assign nnn = opcode[0+:12];
  wire [7:0] kk;
  assign kk = opcode[0+:8];
  wire [3:0] x;
  assign x = opcode[8+:4];
  wire [3:0] y;
  assign y = opcode[4+:4];
  wire [3:0] n;
  assign n = opcode[0+:4];

  // --- Keyboard ---
  // is the key named by the low nibble of Vx held right now (Ex9E / ExA1)
  wire key_vx_down;
  assign key_vx_down = keeb[regs[x][3:0]];

  // Fx0A: wait for a key to be pressed AND released, then store it in Vx (XO-CHIP / Octo behaviour)
  reg  [15:0] keeb_prev;   // keeb as of the previous FSM tick
  wire [15:0] keeb_new;    // keys that went down since the previous tick
  assign keeb_new = keeb & ~keeb_prev;
  reg   [3:0] waitk_key;   // the key Fx0A saw go down, waiting for its release
  reg   [3:0] keeb_new_idx;// lowest-numbered key in keeb_new
  integer key_i;
  always @(*) begin
    keeb_new_idx = 4'd0;
    for (key_i = 15; key_i >= 0; key_i = key_i - 1)
      if (keeb_new[key_i])
        keeb_new_idx = key_i[3:0];
  end

  // store the result of comparisons that happen in opcodes
  reg comparator;

  always @(*)
    casez (opcode)
      16'h3???: comparator = regs[x] == kk; // SKIPEQ
      16'h4???: comparator = regs[x] != kk; // SKIPNE
      16'h5???: comparator = regs[x] == regs[y]; // SKIPEQ
      16'h9???: comparator = regs[x] != regs[y]; // SKIPNE
      16'hE?9E: comparator =  key_vx_down; // SKP  Vx
      16'hE?A1: comparator = ~key_vx_down; // SKNP Vx
      default:  comparator = 1'b0;
    endcase

  // --- Debug Interface ---
  assign dbg_pc = pc16;
  assign dbg_opcode = opcode;
  assign dbg_cycle_done = state == SREADHI;
  assign dbg_regs = regs;
  assign dbg_saved_regs = saved_regs;
  assign dbg_i = i;
  assign dbg_stack = stack;
  assign dbg_sp = sp;
  assign dbg_tmdelay_val = dt;
  assign dbg_tmsound_val = st;

  // --- Graphics ---
  wire [15:0]char_addr;
  CPU_CHAR_ADDR_LUT lu1(.hex_char(regs[x][3:0]), .hires(opcode ==? 16'hF?30), .address(char_addr));
  assign gfx_i = i;
  assign gfx_x = regs[x];
  assign gfx_y = regs[y];

  // planes selected by FN01
  reg [1:0] plane_sel;
  // 00FE/00FF clear the whole screen (every plane) when switching resolution, other commands use FN01's planes
  wire is_res_switch;
  assign is_res_switch = (opcode == 16'h00FE) || (opcode == 16'h00FF);
  assign gfx_plane = is_res_switch ? 2'b11 : plane_sel;

  always @(*)
    casez (opcode)
      // 00E0 => GPU CLEAR (00FE/00FF also send a CLEAR, via the default)
      16'h00E0: begin gfx_cmd = 3'd0; gfx_n = 4'd4;         end // gfx_n = 4 is not important, but hopefully minimizes synthesis complexity
      // DXYN*    Show N-byte sprite from M(I) at coords (VX,VY), VF := collision. If N=0 and extended mode, show 16x16 sprite.
      16'hD???: begin gfx_cmd = 3'd1; gfx_n = n; end
      // 00CN*    Scroll display N lines down
      16'h00C?: begin gfx_cmd = 3'd2; gfx_n = n; end
      // 00FB*    Scroll display 4 pixels right
      16'h00FB: begin gfx_cmd = 3'd3; gfx_n = 4'd4;         end
      // 00FC*    Scroll display 4 pixels left
      16'h00FC: begin gfx_cmd = 3'd4; gfx_n = 4'd4;         end
      // scroll-up n (0x00DN) scroll the contents of the display up by 0-15 pixels.
      16'h00D?: begin gfx_cmd = 3'd5; gfx_n = n; end
      default:  begin gfx_cmd = 3'd0; gfx_n = 4'd4;         end
    endcase

  // --- Jumps ---
  // BNNN target. NOTE: PC has no LSB, so an odd NNN+V0 gets rounded down to an even address
  wire [11:0] bnnn_target;
  assign bnnn_target = nnn + {4'd0, regs[0]};

  // --- Memory Stuff ---
  // 5XY2/5XY3 walk the registers from VX to VY, which can go up or down
  wire is_range_op;
  assign is_range_op = (opcode ==? 16'h5??2) || (opcode ==? 16'h5??3);
  wire lw_ascending;
  assign lw_ascending = is_range_op ? (y >= x) : 1'b1;
  wire [3:0] lw_reg_base;
  assign lw_reg_base = is_range_op ? x : 4'd0;

  // last offset of the transfer: offsets 0..lw_end_offset are moved
  reg [3:0]lw_end_offset;
  always @(*)
    casez (opcode)
      // Fx33 - LD B, Vx   Store BCD representation of Vx in memory locations I, I+1, and I+2.
      16'hF?33: lw_end_offset = 4'd2;
      // Fx55 - LD [I], Vx   Store registers V0 through Vx in   memory starting at location I.
      // Fx65 - LD Vx, [I]   Read  registers V0 through Vx from memory starting at location I.
      // saveflags vx (0xFN75) save v0-vn to flag registers. (generalizing SCHIP).
      // loadflags vx (0xFN85) restore v0-vn from flag registers. (generalizing SCHIP).
      16'hF?55, 16'hF?65, 16'hF?75, 16'hF?85: lw_end_offset = x;
      // save vx - vy (0x5XY2) save an inclusive range of registers to memory starting at i. (ORDER CAN BE DECENDING OR ASCENDING!)
      // load vx - vy (0x5XY3) load an inclusive range of registers from memory starting at i. (ORDER CAN BE DESCENDING OR ASCENDING!)
      16'h5??2, 16'h5??3: lw_end_offset = x > y ? x - y : y - x;
      // audio (0xF002) store 16 bytes starting at i in the audio pattern buffer.
      16'hF002: lw_end_offset = 4'd15;
      default:  lw_end_offset = 4'd0;
    endcase
  // offset into the transfer: memory always goes I, I+1, I+2...
  reg [3:0]lw_offset;
  wire [15:0] mem_offset;
  assign mem_offset = i + {12'd0, lw_offset};
  // ...while the register goes up or down from lw_reg_base
  wire [3:0] ld_reg_idx;
  assign ld_reg_idx = lw_ascending ? lw_reg_base + lw_offset : lw_reg_base - lw_offset;

  task ld_loop;
    lw_offset <= lw_offset + 4'd1;
    if (lw_offset >= lw_end_offset) begin
      if (opcode ==? 16'hF?65 || opcode ==? 16'hF?55)
        i <= i + {12'd0, x} + 16'd1;
      state <= SCOMP_LD_LDONE;
    end
  endtask

  // --- States ---
  // -- GATED ON tick_en_instr --
  localparam SREADHI       = 6'b000001; // read opcode high byte
  localparam SREADLO       = 6'b000010; // read opcode low byte
  // scomp* compute states
  localparam SCOMP_START   = 6'b000100;
  localparam SCOMP_WAITK   = 6'b000101; // Fx0A: wait for a key to go down
  localparam SCOMP_WAITK_R = 6'b000110; // Fx0A: wait for that key to come back up
  localparam SSKIP_HI      = 6'b000111; // skip: read the next opcode's high byte (is it F000?)
  localparam SSKIP_LO      = 6'b001000; // skip: read the next opcode's low byte
  localparam SCOMP_GFXWAIT = 6'b010100; // wait for gfx_busy to be zero
  // for large data transfer operations...
  localparam SCOMP_LD_SWMEM= 6'b100100; // save/write memory
  localparam SCOMP_LD_LFMEM= 6'b101100; // load/read memory: put the address on the bus
  localparam SCOMP_LD_LWREG= 6'b110100; // load/write registers from mem_read_data
  localparam SCOMP_LD_SFLAG= 6'b111100; // save to flags
  localparam SCOMP_LD_LFLAG= 6'b001001; // load from flags
  localparam SCOMP_LD_LAUD2= 6'b100101; // save to audio buffer
  localparam SCOMP_LD_LDONE= 6'b101101; // clean up

  // STAGE ONE - FETCH INSTRUCTION
  // - read 2 bytes @ PC from ram -> `opcode`
  // bytes in ram are ->>> HILO so we read HI of opcode and then LO
  // Memory timing: mem_addr is set on one tick_fsm edge and mem_read_data is read on the next one.
  // RAM runs on the 100 MHz clock, so it has ~100 clocks to answer in between.

  task jump_instr(input [11:1] addr);
    // update PC
    pc <= addr;
    // put PC on the bus
    mem_addr <= {4'd0, addr, 1'b0}; // technically we could wire the last bit and it SHOULD work, but that's more liable to UB
    mem_write_en <= 1'b0; // read!
    // next state
    state <= SREADHI;
  endtask

  task next_instr;
    jump_instr(pc + 11'd1); // PC is missing LSB, so PC+1 is equiv to PC+2
  endtask

  // skipping has to look at the next opcode first: F000 NNNN is 4 bytes long, so it needs a bigger skip
  task skip_instr;
    mem_addr <= {4'd0, pc + 11'd1, 1'b0}; // high byte of the next instruction
    mem_write_en <= 1'b0;
    state <= SSKIP_HI;
  endtask

  task t_call(input [11:1] addr);
    sp <= sp + 1;
    stack[sp] <= pc + 11'd1;
    jump_instr(addr);
  endtask

  task t_return();
    sp <= sp - 1;
    pc <= stack[sp - 1];
    // put PC on the bus
    mem_addr <= {4'd0, stack[sp - 1], 1'b0}; // technically we could wire the last bit and it SHOULD work, but that's more liable to UB
    mem_write_en <= 1'b0; // read!
    // next state
    state <= SREADHI;
  endtask

  function [7:0]sat_dec8_if(input[7:0]a, input cond);
    begin
      if (cond)
        sat_dec8_if = |a ? a - 1 : 8'd0;
      else
        sat_dec8_if = a;
    end
  endfunction

  integer aud_rst_i;
  integer reg_rst_i;
  integer rfl_rst_i;
  integer stack_rst_i;
  always @(posedge tick_fsm) if (reset || sys_reset) begin
    // reset outputs!
    mem_addr       <= 16'h0200;
    mem_write_data <=  8'h00;
    mem_write_en   <=  1'b0;

    gfx_start <= 1'b0;
    plane_sel <= 2'b01; // select only plane 1, chip-8 default
    hires     <= 1'b0;

    audio_pitch <= 8'h40; // 4000Hz
    for (aud_rst_i = 0; aud_rst_i < 16; aud_rst_i = aud_rst_i + 1) // :ct:
      audio_pattern[aud_rst_i] <= 8'h00; // as specified

    for (reg_rst_i = 0; reg_rst_i < 16; reg_rst_i = reg_rst_i + 1)
      regs[reg_rst_i] <= 8'h00;

    if (sys_reset)
      for (rfl_rst_i = 0; rfl_rst_i < 16; rfl_rst_i = rfl_rst_i + 1)
        saved_regs[rfl_rst_i] <= 8'h00;

    sp <= 4'h0;
    for (stack_rst_i = 0; stack_rst_i < 16; stack_rst_i = stack_rst_i + 1)
      stack[stack_rst_i] <= 11'h000;

    halted     <= 1'b0;
    bad_opcode <= 1'b0;

    pc <= 11'h100; // 12'h200 with LSB dropped
    i  <= 16'h0000;

    dt <= 8'h0;
    st <= 8'h0;

    state  <= SREADHI;
    opcode <= 16'h0000;
    fetch_large_argument <= 1'b0;

    lw_offset <= 4'h0;
    keeb_prev <= 16'h0000;
    waitk_key <= 4'h0;
  end else if (~halted) begin
    keeb_prev <= keeb;
    // handle timers AND timer instructions
    dt <= sat_dec8_if((state == SCOMP_START && opcode ==? 16'hF?15) ? regs[x] : dt, tick_en_60hz);
    st <= sat_dec8_if((state == SCOMP_START && opcode ==? 16'hF?18) ? regs[x] : st, tick_en_60hz);
    // normal execution
    casez (state)
      SREADHI: begin
        gfx_start <= 1'b0; // end gfx op
        // read in high byte, if we are ready to proceed
        if (tick_en_instr) begin
          opcode[8+:8] <= mem_read_data;
          mem_addr <= {4'd0, pc, 1'b1}; // read the second (lower) byte
          state <= SREADLO;
        end
      end
      SREADLO: begin
        // ...actually, at this point we *do* know what the full opcode is...
        opcode[0+:8] <= mem_read_data;
        // -- S1B --
        if (fetch_large_argument) begin
          // phase II of 0xF000 `LDI long`: these 2 bytes are the address, not an opcode
          fetch_large_argument <= 1'b0;
          i <= {opcode[8+:8], mem_read_data};
          next_instr();
        end else begin
          // normal begin instruction
          state <= SCOMP_START;
        end
      end
      SCOMP_START: begin
        casez (opcode)
          // 00EE => RET
          16'h00EE: begin t_return(); end
          // 0NNN => IGN
          // IGNORED (call machine language instruction doesn't even make sense... this isn't an emulator!)
          // 16'h0xxx: NOT IMPLEMENTED because some SCHIP/XO-CHIP instructions use this!
          // 1NNN => JMP
          16'h1???: begin jump_instr(nnn[11:1]); end
          // 2NNN => CALL
          16'h2???: begin t_call(nnn[11:1]); end
          // aNNN => LDI
          16'hA???: begin i <= {4'b0, nnn}; next_instr(); end
          // bNNN => JMPO
          16'hB???: begin jump_instr(bnnn_target[11:1]); end
          // Fx1E => ADI
          16'hF?1E: begin i <= i + {8'd0, regs[x]}; next_instr(); end

          // i := long NNNN (0xF000, 0xNNNN) load i with a 16-bit address.
          16'hF000: begin fetch_large_argument <= 1'b1; next_instr(); end // there is logic in SREADLO to finish this operation

          // 3XKK => SKIPEQ, 4KKK => SKIPNE, 5XY0 SKIPEQ
          // 9XY0 => SKIPNE
          // Ex9E - SKP Vx
          // ExA1 - SKNP Vx
          16'h3???, 16'h4???, 16'h5??0, 16'h9??0, 16'hE?9E, 16'hE?A1:
            if (comparator)
              skip_instr();
            else
              next_instr();
          // Fx0A - WAITK Vx
          16'hF?0A: state <= SCOMP_WAITK;

          // 6XKK => LOAD X<=KK
          // 7XKK => ADD X<=X+KK - does NOT set VF!!
          // cXKK => RNG Vx<=RAND&KK
          16'h6???, 16'h7???, 16'hC???: begin regs[x] <= alu_result; next_instr(); end // none set VF
          // 8XYO => ALU OPERATION Vx/Vf <= OP Vx Vy
          16'h8??0, 16'h8??1, 16'h8??2, 16'h8??3, 16'h8??4, 16'h8??5, 16'h8??6, 16'h8??7, 16'h8??E: begin
            if (x != 4'hF)
              regs[x] <= alu_result;
            if (alu_flag_set)
              regs[4'hF] <= {7'h0, alu_flag};
            next_instr();
          end
          // Fx07 - LD Vx, DT
          16'hF?07: begin regs[x] <= dt; next_instr(); end

          // Fx15 - LD DT, Vx
          // Fx18 - LD ST, Vx
          // (dt/st are loaded by the timer lines at the top of this always block)
          16'hF?15, 16'hF?18: begin next_instr(); end
          // pitch := vx (0xFX3A) set the audio pattern playback rate to 4000*2^((vx-64)/48)Hz.
          16'hF?3A: begin audio_pitch  <= regs[x]; next_instr(); end

          // plane n (0xFN01) select zero or more drawing planes by bitmask (0 <= n <= 3).
          16'hF?01: begin plane_sel <= x[1:0]; next_instr(); end
          // 00FE*    Disable extended screen mode
          // 00FF*    Enable extended screen mode for full-screen graphics
          // XO-CHIP clears the screen on a resolution switch, so this also sends a CLEAR (all planes)
          16'h00FE, 16'h00FF: begin hires <= opcode[0]; gfx_start <= 1'b1; state <= SCOMP_GFXWAIT; end

          // 00E0 => GPU CLEAR
          // 00CN*    Scroll display N lines down
          // 00DN     Scroll display N lines up (XO-CHIP)
          // 00FB*    Scroll display 4 pixels right
          // 00FC*    Scroll display 4 pixels left
          // DXYN*    Show N-byte sprite from M(I) at coords (VX,VY), VF := collision. If N=0 and extended mode, show 16x16 sprite.
          16'h00E0, 16'h00C?, 16'h00D?, 16'h00FB, 16'h00FC, 16'hD???: begin gfx_start <= 1'b1; state <= SCOMP_GFXWAIT; end

          // Fx29 - LD F, Vx
          // x Set I = location of **5-byte** sprite for hex digit Vx.
          // FX30*    Point I to **10-byte** font sprite for digit VX
          16'hF?29, 16'hF?30: begin i <= char_addr; next_instr(); end

          // Fx33 - LD B, Vx   Store BCD representation of Vx in memory locations I, I+1, and I+2.
          // Fx55 - LD [I], Vx   Store registers V0 through Vx in   memory starting at location I.
          // 5XY2 save an inclusive range of registers to memory starting at i. (ORDER CAN BE DECENDING OR ASCENDING!)
          16'hF?33, 16'hF?55, 16'h5??2: begin lw_offset <= 4'd0; state <= SCOMP_LD_SWMEM; end
          // Fx65 - LD Vx, [I]   Read  registers V0 through Vx from memory starting at location I.
          // 5XY3 load an inclusive range of registers from memory starting at i. (ORDER CAN BE DESCENDING OR ASCENDING!)
          // F002 store 16 bytes starting at i in the audio pattern buffer.
          16'hF?65, 16'h5??3, 16'hF002: begin lw_offset <= 4'd0; state <= SCOMP_LD_LFMEM; end
          // FN75 save v0-vn to flag registers. (generalizing SCHIP).
          16'hF?75          : begin lw_offset <= 4'd0; state <= SCOMP_LD_SFLAG; end
          // FN85 restore v0-vn from flag registers. (generalizing SCHIP).
          16'hF?85          : begin lw_offset <= 4'd0; state <= SCOMP_LD_LFLAG; end

          // 00FD*    Exit CHIP interpreter
          16'h00FD: begin halted <= 1'b1; end

          // report errors / invalid instructions
          default: begin halted <= 1'b1; bad_opcode <= 1'b1; end
        endcase
      end
      // --- skip: is the instruction we're skipping the 4-byte F000 NNNN? ---
      SSKIP_HI: begin
        if (mem_read_data == 8'hF0) begin
          mem_addr <= {4'd0, pc + 11'd1, 1'b1}; // low byte of the next instruction
          state <= SSKIP_LO;
        end else
          jump_instr(pc + 11'd2);
      end
      SSKIP_LO: begin
        if (mem_read_data == 8'h00)
          jump_instr(pc + 11'd3); // skip F000 and its 2-byte argument
        else
          jump_instr(pc + 11'd2);
      end
      // --- Fx0A ---
      SCOMP_WAITK: begin
        if (|keeb_new) begin
          waitk_key <= keeb_new_idx;
          state <= SCOMP_WAITK_R;
        end
      end
      SCOMP_WAITK_R: begin
        if (~keeb[waitk_key]) begin
          regs[x] <= {4'h0, waitk_key};
          next_instr();
        end
      end
      // --- graphics: gfx_start was raised one tick ago, the engine is now busy until it's done ---
      SCOMP_GFXWAIT: begin
        gfx_start <= 1'b0;
        if (~gfx_busy) begin
          // for draw, VF must be set if collision occurs
          if (opcode ==? 16'hD???)
            regs[4'hF] <= {7'h0, gfx_collision};
          next_instr();
        end
      end
      // Fx33/Fx55/5xy2 (SWMEM): one byte per tick
      SCOMP_LD_SWMEM: begin
        mem_write_en <= 1'b1;
        mem_addr <= mem_offset;
        if (opcode ==? 16'hF?33)
          mem_write_data <= {4'b0, vx_as_bcd[lw_offset[1:0]]}; // hundreds, tens, ones
        else
          mem_write_data <= regs[ld_reg_idx];
        ld_loop();
      end
      // Fx65/5xy3/F002 (LFMEM): put the address on the bus, the data is read on the next tick
      SCOMP_LD_LFMEM: begin
        mem_addr <= mem_offset;
        if (opcode == 16'hF002)
          state <= SCOMP_LD_LAUD2;
        else
          state <= SCOMP_LD_LWREG;
      end
      // Fx65/5xy3 p2 (LWREG): mem_read_data is set
      SCOMP_LD_LWREG: begin
        regs[ld_reg_idx] <= mem_read_data;
        ld_loop();
        if (lw_offset < lw_end_offset)
          state <= SCOMP_LD_LFMEM;
      end
      // F002 p2 (LAUD2): mem_read_data is set
      SCOMP_LD_LAUD2: begin
        audio_pattern[lw_offset] <= mem_read_data;
        ld_loop();
        if (lw_offset < lw_end_offset)
          state <= SCOMP_LD_LFMEM;
      end
      // Fx75 (SFLAG): one register per tick
      SCOMP_LD_SFLAG: begin
        saved_regs[lw_offset] <= regs[lw_offset];
        ld_loop();
      end
      // Fx85 (LFLAG): one register per tick
      SCOMP_LD_LFLAG: begin
        regs[lw_offset] <= saved_regs[lw_offset];
        ld_loop();
      end
      SCOMP_LD_LDONE: begin
        mem_write_en <= 1'b0;
        // (Fx55/Fx65 advance I in ld_loop. XO-CHIP quirk; 5XY2/5XY3 don't touch I.)
        next_instr();
      end
      default: halted <= 1'b1; // invalid state, halt
    endcase
  end
endmodule
