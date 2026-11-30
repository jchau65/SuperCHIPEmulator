`timescale 1ns/1ps

module CPU_REG_FILE(
  // values of x and y, where to read from for vx/vy
  input  [3:0] rd_x, rd_y,
  // values of vx/vy
  output [7:0] vx, vy,
  // clock on which writes occur
  input        clock,
  // reset when held through clock
  input        reset,
  // hold up through clock to write `write_data` to `write_addr`
  input        write,
  // addr to write to
  input  [3:0] write_addr,
  // data to write
  input  [7:0] write_data
);
  // 16 8-bit registers V0-VF
  reg [7:0]register[15:0];

  // current registers
  assign vx = register[rd_x];
  assign vy = register[rd_y];

  // write
  integer i;
  always @(posedge clock) if (reset)
    for (i = 0; i < 16; i = i + 1) // :ct:
      register[i] <= 8'h00;
  else if (write)
    register[write_addr] <= write_data;
endmodule
