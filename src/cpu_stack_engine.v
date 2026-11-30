`timescale 1ns/1ps

module CPU_STACK_ENGINE(
  // hold through clock to either push or pop the stack
  input         do_pp, 
  // clock
  input         clock,
  // hold through clock to clear the stack
  input         reset,
  // 1 = push, 0 = pop
  input         direction,
  // new value to put on top of the stack
  input  [11:1] new_val, 
  // current value on top of the stack
  output [11:1] top_val 
);
  // - the stack: 172-bit stack, or 16 calls. 12 is required for CHIP-8 but "modern emulators may wish to allow for more" (great)
  reg [11:1]stack[15:0];
  // stack pointer, 4-bits equiv 16 calls
  reg  [3:0]sp;
  wire [3:0]sp_next; // sp +/- direction
  assign sp_next = direction ? sp + 1 : sp - 1;
  assign top_val = stack[sp];

  integer i;
  always @(posedge clock) if (reset) begin
    sp <= 4'h0;
    for (i = 0; i < 16; i = i + 1) // :ct:
      stack[i] <= 11'h000;
  end else if (do_pp) begin
    sp <= sp_next;
    // for push this works as intended, for pop, it performs a write that never will be seen!
    // no branching or gating is needed
    stack[sp] <= new_val;
  end
endmodule

