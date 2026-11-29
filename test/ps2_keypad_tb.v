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