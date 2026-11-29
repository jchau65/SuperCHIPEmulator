// testbench for ps2_keypad.v

// plays the keyboard: send_byte() drives a full 11-bit PS/2
// frame with data changing while ps2_clk is high and being read
// on the falling edge.

// Tests:
//  1. reset -> all keys released
//  2. every one of the 16 mapped keys: press sets the right bit + keeb_last,
//     release (F0 xx) clears it
//  3. two keys held at once, release one, the other stays held
//  4. unmapped key does nothing
//  5. extended keys (E0 xx / E0 F0 xx) are ignored, even if xx is a mapped code
//  6. frame with bad parity is dropped, the next good frame still works
//  7. truncated frame (keyboard stops mid-byte) -> timeout -> resync
//  8. short glitch on ps2_clk is filtered out
//  9. reset while keys are held clears them

`timescale 1ns / 1ps

module ps2_keypad_tb;
    reg clk = 1'b0;
    reg rst = 1'b0;
    reg ps2_clk = 1'b1; // PS/2 lines idle high
    reg ps2_data = 1'b1;
    wire [15:0] keeb;
    wire [3:0] keeb_last;

    ps2_keypad dut (
        .clk(clk),
        .rst(rst),
        .ps2_clk(ps2_clk),
        .ps2_data(ps2_data),
        .keeb(keeb),
        .keeb_last(keeb_last),
    );

    always #5 clk = ~clk; // 100 MHz, using the above timescale


    localparam HALF_BIT = 40_000; // ns -> 80us period, 12.5 kHz PS/2 clock

    integer errors = 0;
    integer checks = 0;

    // ------------ Test 1 - Reset ------------
    
endmodule