`timescale 1ns/1ps

module CPU_Timer(
  // value to load in
  input [7:0]in,
  // on rising edge, if `load` is set, load the counter.
  input clock,
  // hold high through clock to reset the timer
  input reset,
  // hold high through clock to decrement the timer
  input decrement,
  // hold high through clock to load the timer with `input`
  input load,
  // current value
  output reg [7:0]timer,
  // equiv. to value > 1
  output active
);
  // load wins over decrement; otherwise count down to zero and HOLD the value
  // between 60 Hz ticks (the old version cleared the timer on every non-tick cycle)
  always @(posedge clock) if (reset)
    timer <= 8'h00;
  else if (load)
    timer <= in;
  else if (decrement && timer != 8'h00)
    timer <= timer - 8'h01;

  assign active = timer > 8'h1; // Tone will only respond to values greater than x1
endmodule
