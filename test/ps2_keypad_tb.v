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
    localparam PRINT_SUCCESSES = 1'b1; // 1 to print successes

    reg clk = 1'b0;
    reg rst = 1'b1;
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
        .keeb_last(keeb_last)
    );

    always #5 clk = ~clk; // 100 MHz, using the above timescale


    localparam HALF_BIT = 40_000; // ns -> 80us period, 12.5 kHz PS/2 clock

    integer errors = 0;
    integer checks = 0;

    // ------------ Keyboard model helper functions ------------
    
    // send one frame
    // had to rewrite this in old verilog style because verilog extension was screaming at me
    task send_frame;
        input [7:0] data;
        input bad_parity; // put 1 if we want to simulate bad parity
        reg [10:0] f;
        integer i;
        begin
            f = {1'b1, ~^data ^ bad_parity, data, 1'b0}; // stop, parity, data, start
            for (i = 0; i < 11; i = i + 1) begin
                ps2_data = f[i];
                #(HALF_BIT / 2);
                ps2_clk = 1'b0;
                #HALF_BIT;
                ps2_clk = 1'b1;
                #(HALF_BIT /2);
            end
            ps2_data = 1'b1;
            #(HALF_BIT * 2); // inter-byte gap
        end
    endtask

    // sends one frame with a given byte
    task send_byte;
        input [7:0] data;
        begin
            send_frame(data, 1'b0);
        end
    endtask

    // simulates a key press (equivalent to send_byte, BUT easier to read if I add this)
    task press;
        input [7:0] code;
        begin
            send_byte(code);
        end
    endtask

    // simulates a release
    task release_key; // release was taken as a keyword >:( 
        input [7:0] code;
        begin
            send_byte(8'hF0); // release code
            send_byte(code);
        end
    endtask

    // send only the first n bits of a frame, then go silent
    task send_partial;
        input [7:0] data;
        input integer n;
        reg [10:0] f;
        integer i;
        begin  
            f = {1'b1, ~^data, data, 1'b0};
            for (i = 0; i < n; i = i + 1) begin
                ps2_data = f[i];
                #(HALF_BIT / 2);
                ps2_clk = 1'b0;
                #HALF_BIT;
                ps2_clk = 1'b1;
                #(HALF_BIT / 2);
            end
            ps2_data = 1'b1;
        end
    endtask

    // ------------ expect_state() function for checking ------------
    task expect_state;
        input [15:0] exp_keeb;
        input [3:0] exp_last;
        input [8*40-1:0] what;
        begin
            #1000; //let the last frame settle through the pipeline
            checks = checks + 1;
            if (keeb !== exp_keeb || keeb_last !== exp_last) begin
                errors = errors + 1;
                $display("FAIL [%0s] keeb=%h (exp %h)  keeb_last=%h (exp %h)",
                         what, keeb, exp_keeb, keeb_last, exp_last);
            end else if (PRINT_SUCCESSES) begin
                $display("ok   [%0s] keeb=%h (exp %h)  keeb_last=%h (exp %h)",
                         what, keeb, exp_keeb, keeb_last, exp_last);
            end
        end
    endtask

    // ------------ Dictionary to check scan codes ------------
    reg [7:0] code_for [0:15];
    initial begin
        code_for[4'h0] = 8'h22; // X -> 0
        code_for[4'h1] = 8'h16; // 1 -> 1
        code_for[4'h2] = 8'h1E; // 2 -> 2
        code_for[4'h3] = 8'h26; // 3 -> 3
        code_for[4'h4] = 8'h15; // Q -> 4
        code_for[4'h5] = 8'h1D; // W -> 5
        code_for[4'h6] = 8'h24; // E -> 6
        code_for[4'h7] = 8'h1C; // A -> 7
        code_for[4'h8] = 8'h1B; // S -> 8
        code_for[4'h9] = 8'h23; // D -> 9
        code_for[4'hA] = 8'h1A; // Z -> A
        code_for[4'hB] = 8'h21; // C -> B
        code_for[4'hC] = 8'h25; // 4 -> C
        code_for[4'hD] = 8'h2D; // R -> D
        code_for[4'hE] = 8'h2B; // F -> E
        code_for[4'hF] = 8'h2A; // V -> F 
    end

    // ------------ Unmapped scan codes (set 2) for test 4 (AI-GENERATED) ------------
    localparam N_UNMAPPED = 56;
    reg [7:0] unmapped [0:N_UNMAPPED-1];
    initial begin
        // number row, neighbours of the mapped 1-4
        unmapped[0]  = 8'h0E; // `
        unmapped[1]  = 8'h2E; // 5
        unmapped[2]  = 8'h36; // 6
        unmapped[3]  = 8'h3D; // 7
        unmapped[4]  = 8'h3E; // 8
        unmapped[5]  = 8'h46; // 9
        unmapped[6]  = 8'h45; // 0  (NOT key 0 -- that's X)
        unmapped[7]  = 8'h4E; // -
        unmapped[8]  = 8'h55; // =
        unmapped[9]  = 8'h66; // Backspace
        // letters right of the mapped block
        unmapped[10] = 8'h2C; // T
        unmapped[11] = 8'h34; // G
        unmapped[12] = 8'h32; // B
        unmapped[13] = 8'h35; // Y
        unmapped[14] = 8'h33; // H
        unmapped[15] = 8'h31; // N
        unmapped[16] = 8'h4D; // P
        unmapped[17] = 8'h3A; // M
        // keys left of / around the block
        unmapped[18] = 8'h0D; // Tab
        unmapped[19] = 8'h58; // Caps Lock
        unmapped[20] = 8'h12; // Left Shift
        unmapped[21] = 8'h14; // Left Ctrl
        unmapped[22] = 8'h11; // Left Alt
        unmapped[23] = 8'h29; // Space
        unmapped[24] = 8'h5A; // Enter
        unmapped[25] = 8'h76; // Esc
        unmapped[26] = 8'h59; // Right Shift
        // punctuation
        unmapped[27] = 8'h54; // [
        unmapped[28] = 8'h5B; // ]
        unmapped[29] = 8'h4C; // ;
        unmapped[30] = 8'h52; // '
        unmapped[31] = 8'h41; // ,
        unmapped[32] = 8'h49; // .
        unmapped[33] = 8'h4A; // /
        // function keys (F7 = 83 is the only code above 7F)
        unmapped[34] = 8'h05; // F1
        unmapped[35] = 8'h06; // F2
        unmapped[36] = 8'h04; // F3
        unmapped[37] = 8'h0C; // F4
        unmapped[38] = 8'h83; // F7
        unmapped[39] = 8'h07; // F12
        // numpad (no E0 prefix -- 75 here is keypad 8, not up-arrow)
        unmapped[40] = 8'h70; // KP 0
        unmapped[41] = 8'h69; // KP 1
        unmapped[42] = 8'h72; // KP 2
        unmapped[43] = 8'h7A; // KP 3
        unmapped[44] = 8'h6B; // KP 4
        unmapped[45] = 8'h73; // KP 5
        unmapped[46] = 8'h75; // KP 8
        unmapped[47] = 8'h77; // Num Lock
        unmapped[48] = 8'h7C; // KP *
        unmapped[49] = 8'h79; // KP +
        // non-key bytes a keyboard can send
        unmapped[50] = 8'hAA; // self-test passed (sent on plug-in)
        unmapped[51] = 8'hFA; // ACK
        unmapped[52] = 8'hEE; // echo
        unmapped[53] = 8'hFE; // resend request
        unmapped[54] = 8'h00; // key detection error / overrun
        unmapped[55] = 8'hFF; // key detection error / overrun
    end

    // ------------ Test sequence ------------
    integer k;
    initial begin
        $dumpfile("ps2_keypad_tb.vcd");
        $dumpvars(0, ps2_keypad_tb);

        // ------------ Test 1 - Reset ------------
        $display("");
        $display("------------------ TEST 1 - RESET ------------------");
        repeat (10) @(posedge clk);
        rst = 1'b1;
        expect_state(16'h0000, 4'h0, "1 after reset");
        
        #10;
        rst = 1'b0;


        // ------------ Test 2 - 16 Keys ------------
        $display("");
        $display("------------------ TEST 2 - KEY PRESSES/RELEASES ------------------");
        for (k = 0; k < 16; k = k + 1) begin
            press(code_for[k]);
            expect_state(16'h0001 << k, k[3:0], "2 press key");
            release_key(code_for[k]);
            expect_state(16'h0000, k[3:0], "2 release key");
        end

        // ------------ Test 3 - 2 keys held at once, release one ------------
        $display("");
        $display("------------------ TEST 3 - 2 KEY PRESSES AT ONCE --> RELEASE ONE ------------------");
        for (k = 0; k < 16; k = k + 1) begin
            press(code_for[k]); 
            press(code_for[(k + 1) % 16]); 
            expect_state(16'h0003 << k | 16'h0003 >> (16 - k), k + 1, "3 hold 2 keys");
            release_key(code_for[k]);
            expect_state(16'h0001 << (k + 1) | 16'h0001 >> (16 - (k + 1)), k + 1, "3 release 1, 1 still held");
            release_key(code_for[(k + 1) % 16]);
            expect_state(16'h0000, k + 1, "3 release last");
        end

        // ------------ Test 4 - Unmapped key ------------
        $display("");
        $display("------------------ TEST 4 - UNMAPPED KEY ------------------");
        for (k = 0; k < N_UNMAPPED; k = k + 1) begin
            press(unmapped[k]);
            expect_state(16'h0000, 4'h0, "4 press unmapped ignored");
            release_key(unmapped[k]);
            expect_state(16'h0000, 4'h0, "4 release unmapped ignored");
        end

        // ------------ Test 5 - Extended Keys ------------
        $display("");
        $display("------------------ TEST 5 - EXTENDED KEYS ------------------");
        press(code_for[4'hF]);
        release_key(code_for[4'hF]);
        for (k = 0; k < 16; k = k + 1) begin
            send_byte(8'hE0);
            press(code_for[k]);
            expect_state(16'h0000, k - 1, "5 extended key press ignored");
            press(code_for[k]);
            expect_state(16'h0001 << k, k, "5 press key");
            send_byte(8'hE0);
            release_key(code_for[k]);
            expect_state(16'h0001 << k, k, "5 extended release 1 ignored");
            release_key(code_for[k]);
            expect_state(16'h0000, k, "5 release 1");
        end

        // ------------ Test 6 - Bad parity -------------
        $display("");
        $display("------------------ TEST 6 - BAD PARITY DROPS ------------------");
        press(code_for[4'hF]);
        release_key(code_for[4'hF]);
        for (k = 0; k < 16; k = k + 1) begin
            send_frame(code_for[k], 1'b1);
            expect_state(16'h0000, k - 1, "6 press key bad parity ignored");
            send_frame(code_for[k], 1'b0);
            expect_state(16'h0001 << k, k[3:0], "6 press key");
            release_key(code_for[k]);
            expect_state(16'h0000, k[3:0], "6 release key");
        end

        // ------------ Test 7 - Truncated frame ------------
        $display(""); 
        $display("------------------ TEST 7 - TRUNCATED FRAME -----------------");
        press(code_for[4'hF]);
        release_key(code_for[4'hF]);
        for(k = 0; k < 16; k = k + 1) begin
            send_partial(code_for[k], 6);
            #2_000_000; // >1ms TIMEOUT
            expect_state(16'h0000, k - 1, "7 truncated frame ignored");
            press(code_for[k]);
            expect_state(16'h0001 << k, k, "7 normal key press");
            send_byte(8'hF0);
            send_partial(code_for[k], 6);
            #2_000_000;
            expect_state(16'h0001 << k, k, "7 truncated release ignored");
            release_key(code_for[k]);
            expect_state(16'h0000, k, "7 normal key release");
        end

        // ------------ Test 8 - Short glitch ------------
        $display("");
        $display("------------------ TEST 8 - SHORT GLITCH ------------------");
        for (k = 0; k < 16; k = k + 1) begin
            #10_000;
            ps2_clk = 1'b0; 
            #30; 
            ps2_clk = 1'b1;
            #10_000;
            press(code_for[k]);                             
            expect_state(16'h0001 << k, k, "8 glitch filtered, next byte ok");
            release_key(code_for[k]);
        end

        // ----------- Test 9 - Reset while keys are held ------------
        $display("");
        $display("------------------ TEST 9 - RESET WHILE KEYS ARE HELD ------------------");
        press(code_for[4'h1]);
        press(code_for[4'h2]);
        press(code_for[4'h3]);
        press(code_for[4'h4]);
        expect_state(16'h001E, 4'h4, "9 4 keys held");
        rst = 1'b1;
        expect_state(16'h0000, 4'h0, "9 reset while keys are held");

        // Final result display
        $display("----------------------------------------------------------------------------------------------");
        if (errors == 0)
            $display("PASS: ps2_keypad - %0d checks", checks);
        else
            $display("FAIL: ps2_keypad - %0d of %0d checks failed", errors, checks);
        
        // finish line
        $finish;
    end
endmodule