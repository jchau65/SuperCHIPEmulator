`timescale 1ns/1ps

// Font Lookup Tables
//
// Fonts live at the bottom of RAM (preloaded by ram.v from font.mem, and by fuzz/runner.v):
//   0x000-0x04F  small font: 16 chars x 5 bytes  (Fx29)
//   0x050-0x0EF  large font: 16 chars x 10 bytes (Fx30, XO-CHIP includes A-F)

module CPU_CHAR_ADDR_LUT(
  input   [3:0]hex_char,
  input        hires,
  output [15:0]address
);
  localparam [15:0] SMALL_FONT_BASE = 16'h0000;
  localparam [15:0] LARGE_FONT_BASE = 16'h0050;

  // x*5 = (x<<2)+x, x*10 = (x<<3)+(x<<1)
  wire [15:0] small_off = {10'd0, hex_char, 2'b00} + {12'd0, hex_char};
  wire [15:0] large_off = {9'd0, hex_char, 3'b000} + {11'd0, hex_char, 1'b0};

  assign address = hires ? LARGE_FONT_BASE + large_off : SMALL_FONT_BASE + small_off;
endmodule
