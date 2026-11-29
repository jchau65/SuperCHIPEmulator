// General documentation to be added later to the main google doc

// PS/2 keyboard -> 16-key CHIP-8 hex keypad

// Artix-7 FPGA's port goes through an on-board USB HID host
// that emulates a PS/2 keyboard on PS2_CLK / PS2_DATA.

// Key layout (standard CHIP-8 mapping):
//      Keyboard        CHIP-8
//      1 2 3 4    ->   1 2 3 C
//      Q W E R    ->   4 5 6 D
//      A S D F    ->   7 8 9 E
//      Z X C V    ->   A 0 B F

`timescale 1ns / 1ps

module ps2_keypad #(
    parameter FILTER_LEN = 8,        // ps2_clk glitch filter length (clk cycles)
    parameter TIMEOUT = 17'd100_000
) (
    input wire        clk,       // 100 MHz board clock
    input wire        rst,     // active-high synchronous reset which sets all keys to released
    input wire        ps2_clk,   // keyboard clock (10 - 16.7 kHz)
    input wire        ps2_data,  // keyboard data
    output reg [15:0] keeb,      // bit k = 1 while hex key k is held
    output reg [3:0]  keeb_last  // most recently pressed mapped key (0-F), number encoded
);

    // ------------ Synchronizers ------------
    reg [1:0] clk_sync = 2'b11; 
    reg [1:0] data_sync = 2'b11;
    always @(posedge clk) begin
       clk_sync <= {clk_sync[0], ps2_clk}; // first bit carries the value of ps2_clk one cycle delayed, effectively
                                           // second bit carries the raw value of ps2_clk
       data_sync <= {data_sync[0], ps2_data}; // first bit carries the value of ps2_data one cycle delayed, effectively. 
                                              // second bit carries the raw value of ps2_data
    end
    wire ps2_clk_s = clk_sync[1]; // wire to carry out the synchronized signal of ps2_clk
    wire ps2_data_s = data_sync[1]; // wire to carry out the syncrhonized signal of ps2_data

    // ------------ Glitch filter on PS/2 clock ------------
    reg [FILTER_LEN-1:0] filt_sr = {FILTER_LEN{1'b1}}; // initial value of filter: 8'b11111111
    reg ps2_clk_f = 1'b1; 
    reg ps2_clk_f_prev = 1'b1;
    always @(posedge clk) begin 
        filt_sr <= {filt_sr[FILTER_LEN-2:0], ps2_clk_s}; // shifts everything one bit to the left and 
                                                         // makes the last bit the value of ps2_clk_s

        // if every bit is 1                                                 
        if (&filt_sr) 
            ps2_clk_f <= 1'b1;

        // if every bit is 0
        else if (~|filt_sr) 
            ps2_clk_f <= 1'b0;

        ps2_clk_f_prev <= ps2_clk_f; // sets the previous value of ps2_clk_f to this variable
    end 
    wire fall = ps2_clk_f_prev & ~ps2_clk_f; // returns one on the falling edge

    // ------------ Frame Receiver ------------
    reg [10:0] frame;      // uses LSB-first: frame[0] = start bit
    reg [3:0]  bit_count;
    reg [16:0] idle_count;
    reg [7:0]  rx_byte;
    reg        rx_valid;   // 1-cycle pulse when rx_bite is a good byte

    always @(posedge clk) begin
        rx_valid <= 1'b0;
        if (rst) begin
            frame <= 11'd0;
            bit_count <= 4'd0;
            idle_count <= 17'd0;
            rx_byte <= 8'd0;
        end else if (fall) begin // run on the falling edge of ps2_clk
            idle_count <= 17'd0;
            frame <= {ps2_data_s, frame[10:1]}; // shifts right, ps2_data_s becomes MSB
            if (bit_count == 4'd10) begin  
                bit_count <= 4'd0;
                if (frame[1] == 1'b0 &&            // start bit, we check frame[1] instead of frame[0]
                                                   // because the non-blocking assignment doesn't update it
                                                   // until the clock cycle is over
                    ps2_data_s == 1'b1 &&          // stop bit
                    ^frame[10:2] == 1'b1) begin    // odd parity over data+parity
                    rx_byte <= frame[9:2];         // data byte
                    rx_valid <= 1'b1;              // if full frame is valid --> proceed to decoding
                end 
            end else begin
                bit_count <= bit_count + 4'd1; // increments bit_count, when it is correct then we can take full byte
            end
        end else if (bit_count != 4'd0) begin
            // mid-frame: watch for a stalled frame
            if (idle_count == TIMEOUT) begin
                bit_count <= 4'd0;
                idle_count <= 17'd0;
            end else begin
                idle_count <= idle_count + 17'd1;
            end
        end
    end

    // ------------ Decoding scan code to hex key ------------
    reg map_hit;
    reg [3:0] map_key;
    always @(*) begin
        map_hit = 1'b1;
        map_key = 4'h0;
        case (rx_byte)
            8'h16: map_key = 4'h1;  // 1 -> 1
            8'h1E: map_key = 4'h2;  // 2 -> 2
            8'h26: map_key = 4'h3;  // 3 -> 3
            8'h25: map_key = 4'hC;  // 4 -> C
            8'h15: map_key = 4'h4;  // Q -> 4
            8'h1D: map_key = 4'h5;  // W -> 5
            8'h24: map_key = 4'h6;  // E -> 6
            8'h2D: map_key = 4'hD;  // R -> D
            8'h1C: map_key = 4'h7;  // A -> 7
            8'h1B: map_key = 4'h8;  // S -> 8
            8'h23: map_key = 4'h9;  // D -> 9
            8'h2B: map_key = 4'hE;  // F -> E
            8'h1A: map_key = 4'hA;  // Z -> A
            8'h22: map_key = 4'h0;  // X -> 0
            8'h21: map_key = 4'hB;  // C -> B
            8'h2A: map_key = 4'hF;  // V -> F
            default: map_hit = 1'b0; // nothing is hit
        endcase
    end 

    reg release_pending;  // saw F0: next code is a release
    reg extended_pending; // saw E0: next code is an extended key (ignored)

    always @(posedge clk) begin
        if (rst) begin
            keeb <= 16'h0000;
            keeb_last <= 4'h0;
            release_pending <= 1'b0;
            extended_pending <= 1'b0;
        end else if (rx_valid) begin  // if the frame is valid
            if (rx_byte == 8'hE0) begin  // sets extended_pending to 1 if next code is an extended key
                extended_pending <= 1'b1;
            end else if (rx_byte == 8'hF0) begin // knows that the next code is a release
                release_pending <= 1'b1;
            end else begin 
                if (!extended_pending && map_hit) begin // runs when a key is hit and when extended key is not on
                    if (release_pending) begin
                        keeb[map_key] <= 1'b0; // maps to 0 when released (duh)
                    end else begin
                        keeb[map_key] <= 1'b1; // maps to 1 when released
                        keeb_last <= map_key; // sets the keeb_last to the last key pressed
                    end
                end

                // 'releases' both of the pending registers
                release_pending <= 1'b0;
                extended_pending <= 1'b0;
            end
        end
    end
endmodule 