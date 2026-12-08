`timescale 1ns/1ps

// 8-bit add,sub,or,and,xor,shr,shl
module CPU_ALU(input [7:0]vx, vy, input [3:0] op, output reg [7:0]result, output reg flag, output reg write_vf);
  reg cin;
  reg [7:0]addx;
  reg [7:0]addy;
  wire [7:0]adds;
  wire addc;

  assign {addc, adds} = {1'b0, addx} + {1'b0, addy} + {8'd0, cin};

  always @(*) begin
    case (op)
      4'h4: {cin,addx,addy} = {1'b0,  vx,  vy}; // ADD
      4'h5: {cin,addx,addy} = {1'b1,  vx, ~vy}; // SUB x - y
      4'h7: {cin,addx,addy} = {1'b1, ~vx,  vy}; // SUB y - x
      default: {cin,addx,addy} = 17'd0; // assign all three: a missing one infers a latch
    endcase
  end

  always @(*) begin
    case (op)
      4'h0: {result, flag, write_vf} = {vy     , 1'd0 , 1'b0}; // COPY y
      4'h1: {result, flag, write_vf} = {vx | vy, 1'd0 , 1'b0}; // OR
      4'h2: {result, flag, write_vf} = {vx & vy, 1'd0 , 1'b0}; // AND
      4'h3: {result, flag, write_vf} = {vx ^ vy, 1'd0 , 1'b0}; // XOR
      4'h4: {result, flag, write_vf} = {adds   , addc , 1'b1}; // ADD
      4'h5: {result, flag, write_vf} = {adds   , addc , 1'b1}; // SUB x - y (is the carry flag correctly set when borrowing?)
      4'h6: {result, flag, write_vf} = {vy>>1  , vy[0], 1'b1}; // SHR (XO-CHIP/Octo: shifts VY into VX)
      4'h7: {result, flag, write_vf} = {adds   , addc , 1'b1}; // SUB y - x (? same as ^^)
      4'hE: {result, flag, write_vf} = {vy<<1  , vy[7], 1'b1}; // SHL (XO-CHIP/Octo: shifts VY into VX)
      default: {result, flag, write_vf} = {vx  , 1'd0 , 1'b0}; // COPY x
    endcase
  end
endmodule
