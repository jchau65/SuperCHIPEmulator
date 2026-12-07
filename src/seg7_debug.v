// shows the opcode in hex on the eight 7 segment digits:

// AN7 AN6 AN5 AN4 . AN3 AN2 AN1 AN0
// [----- PC ----]   [--- opcode --]


// ai-generated documentation about the 7-segment display logistics
// The 8 digits share one set of segment lines (CA-CG, DP), so only one digit
// can be lit at a time. The module multiplexes: it lights each digit in turn
// puts that digit's pattern on SEG, and moves on.

// With the default REFRESH_BITS = 17 each digit is on for 2^17 cycles
// (1.31 ms @ 100 MHz), so all 8 refresh every 10.5 ms (~95 Hz) -- fast
// enough that the eye sees all 8 lit steadily.

`timescale 1ns / 1ps
module seg7_debug #(
    parameter REFRESH_BITS = 17 // cycles per digit = 2^REFRESH_BITS (so that we can srhink in simultion
                               // because otherwise it would take so long to run the simulation
) (
    input wire        clk,     // board clock
    input wire [15:0] pc,      // program counter
    input wire [15:0] opcode,  // current instruction
    output reg [6:0]  seg,     // segments a-g of the lit digit, active low
    output reg        dp,      // decimal point
    output reg [7:0]  an       // digit select, active low
);

    // ------------ refresh counter ------------
    // top 3 bits pick the digit (0-7); the bits below set how long each stays lit
    reg [REFRESH_BITS + 2: 0] refresh = 0;
    always @(posedge clk) refresh <= refresh + 1'b1;

    wire [2:0] digit = refresh[REFRESH_BITS + 2: REFRESH_BITS];

    // ------------ pick the nibble for this digit -------------
    // digit 0-3 -> opcode (digit 0 = rightmost = lowest nibble)
    // digit 4-7 -> pc
    wire [31:0] both = {pc, opcode};
    wire [3:0]  nibble = both[digit * 4 +: 4]; // "+:" = 4 bits starting at digit * 4

    // ------------ hex -> segments (active low) ------------
    reg [6:0] seg_next;
    always @(*) begin
        case (nibble)
            4'h0: seg_next = 7'b100_0000;
            4'h1: seg_next = 7'b111_1001;
            4'h2: seg_next = 7'b010_0100;
            4'h3: seg_next = 7'b011_0000;
            4'h4: seg_next = 7'b001_1001;
            4'h5: seg_next = 7'b001_0010;
            4'h6: seg_next = 7'b000_0010;
            4'h7: seg_next = 7'b111_1000;
            4'h8: seg_next = 7'b000_0000;
            4'h9: seg_next = 7'b001_0000;
            4'hA: seg_next = 7'b000_1000;
            4'hB: seg_next = 7'b000_0011;
            4'hC: seg_next = 7'b100_0110;
            4'hD: seg_next = 7'b010_0001;
            4'hE: seg_next = 7'b000_0110;
            4'hF: seg_next = 7'b000_1110;
        endcase
    end

    // ------------ drivers -------------
    always @(posedge clk) begin
        an <= ~(8'b0000_0001 << digit); // have to negate because shifting drops bits
        seg <= seg_next;
        dp <= ~(digit == 3'd4);
    end
endmodule