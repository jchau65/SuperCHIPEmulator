`timescale 1ns/1ps

// Font Lookup Tables

module CPU_CHAR_ADDR_LUT(
  input   [3:0]hex_char,
  input        hires,
  output [15:0]address
);
  wire [15:0]map_5b[0:15];
  assign map_5b = { 16'd0, 16'd5, 16'd10, 16'd15, 16'd20, 16'd25, 16'd30, 16'd35, 16'd40, 16'd45, 16'd50, 16'd55, 16'd60, 16'd65, 16'd70, 16'd75 };

  // note that this should be ZERO for addrs > 9
  // (hex letters not supported for high-res mode)
  wire [15:0]map_10b[0:15];
  assign map_10b = { 16'd80, 16'd90, 16'd100, 16'd110, 16'd120, 16'd130, 16'd140, 16'd150, 16'd160, 16'd170, 16'd180, 16'd190, 16'd200, 16'd210, 16'd220, 16'd230 };

  assign address = hires ? map_10b[hex_char] : map_5b[hex_char];
endmodule
