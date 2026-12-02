// General documentation to add to the google doc later

// CPU loads 16 byte pattern buffer using opcode F002. Each bit is one sample of a 1-bit
// waveform: 1 = high, 0 = low.

// There is a pitch register: 8 bits, set with FX3A. It sets how fast the 
// audio is stepped through, controlling the pitch.

// While 'tone' is 1, the pattern is outputted one bit at a time, starting at
// bit 127. After bit 0, the pattern loops back around to bit 127.

// This module essentially walks through all 128 bits of the pattern buffer at
// a programmable rate and pushs the current bit on the IO pin.

// The rate of bits per second is calculated as follows:
// rate = 4000 x 2^((pitch - 64) / 48) bits per second

`timescale 1ns / 1ps
module audio #(
    parameter ACC_BITS = 32    // number of bits in phase accumulator
)
(
    input wire         clk,            // 100 MHz board clock
    input wire         rst,            // silences the output and restarts the pattern
    input wire         tone,           // sounds plays when this is 1
    input wire [7:0]   audio_pitch,    // pitch register
    input wire [127:0] audio_pattern,  // 16 bytes of a waveform
    output             aud_pwm,        // open-drain pin
    output             aud_sd          // 1 turns on the board's audio amplifier
);

    // we need to make the formula for rate, but 2^x isn't computable in hardware directly
    // solution: make a phase accumulator with a lookup table
    // ------------ Lookup table ------------
    reg [ACC_BITS - 1:0] pitch_rom [0:255];
    initial $readmemh("audio_phase_acc.mem", pitch_rom);

    // ------------ Phase accumulator ------------
    reg [ACC_BITS - 1:0] acc;
    reg carry;

    always @(posedge clk) begin
        if (rst || !tone) begin
            acc <= 0;
            carry <= 1'b0; // clears accumulator when tone = 0
        end else {carry, acc} <= acc + pitch_rom[audio_pitch]; 
    end

    // ------------ Pattern stepper -----------
    reg [6:0] counter = 7'd127;
    reg aud_bit;
    always @(posedge clk) begin
        if (rst || !tone) begin
            counter <= 7'd127;
        end else if (carry) begin
            counter <= counter - 1;
        end

        // gives aud_bit it's own if else otehrwise last assignment would "win" 
        if (rst) aud_bit <= 1'b0;
        else     aud_bit <= tone ? audio_pattern[counter] : 1'b0;
    end

    assign aud_pwm = aud_bit ? 1'bz : 1'b0; 
    assign aud_sd = 1'b1;

endmodule