`timescale 1ns / 1ps
module audio_tb();
    reg clk = 1'b0;
    reg rst = 1'b1;
    reg tone = 1'b1;
    reg [7:0] audio_pitch;
    reg [127:0] audio_pattern;
    wire aud_pwm;
    wire aud_sd;

    audio dut (
        .clk(clk),
        .rst(rst),
        .tone(tone),
        .audio_pitch(audio_pitch),
        .audio_pattern(audio_pattern),
        .aud_pwm(aud_pwm),
        .aud_sd(aud_sd)
    );

    always #5 clk = ~ clk; // 100 MHz

    integer errors = 0;
    integer checks = 0;

    // needed to introduce a don't care value into the expect state function
    localparam ANY_COUNT = 8'hFF;
    localparam ANY_ACC = 33'b111111111111111111111111111111111;

    // helper function to check stuff so I don't lose my mind writing if statements
    // compares pwm pin, amp enable, internal counter (optional), accumulator (optional)
    task expect_state;
        input exp_pwm;
        input exp_sd;
        input [7:0] exp_counter; // need 8 bits so I can introduce a don't care into this
        input [32:0] exp_acc; // need 33 bits for the same reason as above
        input [8*40-1:0] what;
        begin
            checks = checks + 1;
            if (aud_pwm !== exp_pwm || (exp_counter != 8'hFF && dut.counter !== exp_counter[6:0]) || aud_sd !== exp_sd || (exp_acc != ANY_ACC && dut.acc !== exp_acc[31:0])) begin
                errors = errors + 1;
                $display("FAIL [%0s] pwm=%b (exp %b) counter=%0d (exp %0d) sd=%b (exp %b) acc=%0d (exp %0d)", what, aud_pwm, exp_pwm, dut.counter, exp_counter, aud_sd, exp_sd, dut.acc, exp_acc);
            end else $display("ok   [%0s] pwm=%b (exp %b) counter=%0d (exp %0d) sd=%b (exp %b) acc=%0d (exp %0d)", what, aud_pwm, exp_pwm, dut.counter, exp_counter, aud_sd, exp_sd, dut.acc, exp_acc);
        end
    endtask

    // generic pass/fail for checks that aren't about the pin state and can be for any conditional
    task check;
        input cond;
        input [8*48-1:0] what;
        begin  
            checks = checks + 1;
            if (!cond) begin
                errors = errors + 1;
                $display("FAIL [%0s]", what);
            end else $display("ok   [%0s]", what);
        end
    endtask

    // measure n gaps between carry pulses at pitch p
    // - every gap must be lo or hi clock cycles
    // - the average must be within 0.1 cycles of exp_avg
    // starts a fresh beep at pitch p
    // waits for the first carry pulse and synces to it
    // records the gap, in clock cycles, to each of the next n pulses using $time
    // checks that every gap is lo or hi, and that the average is within 0.1 cycles of exp_avg
    // returns the average through its output
    task measure_pitch;
        input [7:0] p;
        input integer n;
        input integer lo, hi;
        input real exp_avg;
        output real avg;
        integer j, gap, total, bad_gaps;
        time prev;
        begin
            restart_beep(p, 128'h0);
            @(posedge dut.carry);
            prev = $time;
            total = 0;
            bad_gaps = 0;
            for (j = 0; j < n; j = j + 1) begin
                @(posedge dut.carry);
                gap = ($time - prev) / 10; // ns -> clock cycles
                prev = $time;
                total = total + gap;
                if (gap < lo || gap > hi) begin
                    bad_gaps = bad_gaps + 1;
                    if (bad_gaps <= 5)
                        $display("     pitch %0d gap %0d = %0d cycles (exp %0d-%0d)", p, j, gap, lo, hi);
                end
            end

            avg = total / (n * 1.0);
            $display("     pitch %0d: average %f cycles/bit over %0d bits (exp %f)", p, avg, n, exp_avg);
            check(bad_gaps == 0, "every gap in range");

            // no abs() function exists for reals in Verilog, so check both directions
            check(avg - exp_avg < 0.1 && exp_avg - avg < 0.1, "average within 0.1 cycles");
        end
    endtask
                

    // timing helper - wait n clock edges and then step 1ns
    // so we avoid race conditions
    task tick;
        input integer n;
        begin  
            repeat (n) @(posedge clk);
            #1;
        end
    endtask

    // another timing helper - wait until the next bit is on the output pin
    // carry rises -> counter steps next edge -> aud_bit updates the edge after that
    task next_bit;
        begin
            @(posedge dut.carry);
            tick(5);
        end
    endtask

    // helper to restart beeping sequence
    // turns tone off for a few cycles, sets a new pitch and patten
    // turns tone back on, saves the time in 't_start'
    // tone = 0 clears the accumulator and resets the counter to 127
    time t_start;
    task restart_beep;
        input[7:0] p; // for pitch
        input [127:0] pat; // for pattern
        begin
            tick(1);
            tone = 1'b0;
            tick(3);
            audio_pitch = p;
            audio_pattern = pat;
            tone = 1'b1;
            t_start = $time;
        end
    endtask

    // test 7 -- runs for the whole sim - open drain monitor
    // pwm must be 0 or Z, so this makes sure that is always the case
    integer drive_violations = 0;
    always @(aud_pwm) begin
        if (aud_pwm === 1'b1 || (aud_pwm === 1'bx && !rst)) begin
            drive_violations = drive_violations + 1;
            if (drive_violations <= 5)
                $display("VIOLATION at %0t ns: aud_pwm = %b", $time, aud_pwm);
        end
    end

    // watchdog -- a lot of tests involve waiting, so this test makes sure that after 200 ms the testbench will end
    integer test_num = 0;
    initial begin
        #200_000_000; // change if needed
        $display("");
        $display("FAIL: audio - TIMEOUT during test %0d (a wait never finished:", test_num);
        $display("      carry never pulsed, or aud_pwm never reached the expected level)");
        $display("      %0d of %0d checks had already failed before the timeout", errors, checks);
        $finish;
    end

    // ------------ Test Sequence ------------
    integer k, i;
    integer bad;
    real rate;
    real avg64, avg112;
    integer expected_pitch_rom;
    time t1, t2;
    integer prev_counter;
    initial begin
        $dumpfile("audio_tb.vcd");
        $dumpvars(0, aud_pwm, tone, rst, audio_pitch, dut.counter, dut.carry);

        // ------------ Test 1 - Reset ------------
        $display("");
        test_num = 1;
        $display("------------------ TEST 1 - RESET ------------------");
        audio_pattern = {128{1'b1}};
        tone = 1'b1;
        rst = 1'b1;
        tick(5);
        expect_state(1'b0, 1'b1, 7'd127, 0, "1 silent while rst=1 even with tone=1");
        rst = 1'b0;
        tone = 1'b0;
        tick(3);
        expect_state(1'b0, 1'b1, 7'd127, 0, "1 silent after reset, tone=0");

        // ------------ Test 2 - ROM file integrity ------------
        $display("");
        test_num = 2;
        $display("------------------ TEST 2 - ROM FILE INTEGRITY ------------------");
        for (k = 0; k < 256; k = k + 1) begin
            rate = 4000.0 * $pow(2, (k - 64) / 48.0);
            expected_pitch_rom = $rtoi(rate * 4294967296.0 / 100e6 + 0.5); // wrote out 2^32 as a real because it won't fit in an integer :(
            if (dut.pitch_rom[k] !== expected_pitch_rom) begin
                errors = errors + 1;
                $display("ROM FAIL entry %0d, actual=%h (exp %h)", k, dut.pitch_rom[k], expected_pitch_rom);
            end else begin
                $display("ROM ok   entry %0d, actual=%h (exp %h)", k, dut.pitch_rom[k], expected_pitch_rom);
            end
            checks = checks + 1;
        end

        // ----------- Test 3 - Bit timing ------------
        $display("");
        test_num = 3;
        $display("------------------ TEST 3 - BIT TIMING @ PITCH 64 ------------------");
        measure_pitch(8'd64, 100, 24999, 25000, 24999.955, avg64);

        // ----------- Test 4 - Pitch scaling --------------
        $display("");
        test_num = 4;
        $display("------------------ TEST 4 - PITCH SCALING ------------------");
        measure_pitch(8'd0,   20,  62996, 62997, 62996.381, rate);   // rate reused as scratch
        measure_pitch(8'd16,  20,  50000, 50001, 50000.201, rate);
        measure_pitch(8'd112, 100, 12500, 12501, 12500.014, avg112);
        measure_pitch(8'd255, 200, 1585,  1586,  1585.227,  rate);
        $display("     octave ratio (pitch 64 / pitch 112) = %f", avg64 / avg112);
        check(avg64 / avg112 > 1.999 && avg64 / avg112 < 2.001, "4 +48 pitch = exactly one octave");

        // ----------- Test 5 - Bit order and wraparound ------------
        // makes sure that the counter starts at 127 and counts down with wraparound
        // makes sure the Z is only on bit 128, proving that bit 0 is played last
        $display("");
        test_num = 5;
        $display("------------------ TEST 5 - BIT ORDER + WRAPAROUND ------------------");
        //only bit 127 set: Z in period 1, 0 in periods 2-128, Z again in 129
        restart_beep(8'd255, {1'b1, 127'b0}); // highest pitch so 129 bits take shorter
        tick(5);
        expect_state(1'bz, 1'b1, 7'd127, ANY_ACC, "5a period 1 plays bit 127");
        bad = 0;
        for (i = 2; i <= 128; i = i + 1) begin
            next_bit;
            if(aud_pwm !== 1'b0 || dut.counter !== (128 - i)) bad = bad + 1;
        end
        check(bad == 0, "5a period 2-128 silent, counter 126 -> 0");
        next_bit;
        expect_state(1'bz, 1'b1, 7'd127, ANY_ACC, "5a period 129 wrapped back to 127");
        // only bit 0 set: Z only in period 128
        restart_beep(8'd255, {127'b0, 1'b1});
        tick(5);
        bad = (aud_pwm !== 1'b0);
        for (i = 2; i <= 127; i = i + 1) begin
            next_bit;
            if(aud_pwm !== 1'b0) bad = bad +1;
        end
        check(bad == 0, "5b period 1-127 silent");
        next_bit;
        expect_state(1'bz, 1'b1, 7'd0, ANY_ACC, "5b period 128 plays bit 0");

        // ------------ Test 6 - Byte order ------------
        $display("");
        test_num = 6;
        $display("------------------ TEST 6 - BYTE ORDER ------------------");
        // A5 = 1010_0101 -> Z 0 Z 0 0 Z 0 Z
        restart_beep(8'd255, {8'hA5, 120'h0});
        tick(5);
        expect_state(1'bz, 1'b1, 7'd127, ANY_ACC, "6 bit 1 of A5 (1)");
        next_bit; 
        expect_state(1'b0, 1'b1, 7'd126, ANY_ACC, "6 bit 2 of A5 (0)");
        next_bit; 
        expect_state(1'bz, 1'b1, 7'd125, ANY_ACC, "6 bit 3 of A5 (1)");
        next_bit; 
        expect_state(1'b0, 1'b1, 7'd124, ANY_ACC, "6 bit 4 of A5 (0)");
        next_bit; 
        expect_state(1'b0, 1'b1, 7'd123, ANY_ACC, "6 bit 5 of A5 (0)");
        next_bit; 
        expect_state(1'bz, 1'b1, 7'd122, ANY_ACC, "6 bit 6 of A5 (1)");
        next_bit; 
        expect_state(1'b0, 1'b1, 7'd121, ANY_ACC, "6 bit 7 of A5 (0)");
        next_bit; 
        expect_state(1'bz, 1'b1, 7'd120, ANY_ACC, "6 bit 8 of A5 (1)");

        // ------------ Test 8 - Tone gating ------------
        // starts an all-ones beep, then drops tone part way through a bit.
        // tests to make sure that audio is silent within 2 cycles
        $display("");
        test_num = 8;
        $display("------------------ TEST 8 - TONE GATING ------------------");
        restart_beep(8'd64, {128{1'b1}});
        tick(1000);
        expect_state(1'bz, 1'b1, ANY_COUNT, ANY_ACC, "8 playing (all-ones pattern)");
        tone = 1'b0;
        tick(2);
        expect_state(1'b0, 1'b1, 7'd127, 0, "8 silent within 2 cycles, state cleared");
        check(dut.carry === 1'b0, "8 carry cleared");
        bad = 0;
        for (i = 0; i < 100; i = i + 1) begin // 1 ms, checked every 10 us
            #10000;
            if (aud_pwm !== 1'b0 || dut.carry !== 1'b0) bad = bad + 1;
        end
        check(bad == 0, "8 stays slient for 1 ms");

        // ------------ Test 9 - Clean restart ------------
        $display("");
        test_num = 9;
        $display("------------------ TEST 9 - CLEAN RESTART ------------------");
        restart_beep(8'd64, {1'b1, 127'b0});
        tick(3);
        expect_state(1'bz, 1'b1, 7'd127, ANY_ACC, "9 first bit after restart is 127");
        @(posedge dut.carry);
        $display("     first bit period = %0d cycles", ($time - t_start + 1) / 10);
        check(($time - t_start + 1) / 10 >= 24999 && ($time - t_start + 1) / 10 <= 25001, "9 first bit is a full period");
        // edge case: drop tone on the exact cycle carry is high
        @(posedge dut.carry);
        #1;
        tone = 1'b0;
        // carry is 1 during this cycle
        tick(3);
        tone = 1'b1;
        t_start = $time;
        tick(3);
        expect_state(1'bz, 1'b1, 7'd127, ANY_ACC, "9 restart on a carry cycles still at 127");
        @(posedge dut.carry);
        check(($time - t_start + 1) / 10 >= 24999 && ($time - t_start + 1) / 10 <= 25001, "9 ... and its first bit is a full period");

        // ------------ Test 10 - Reset during playback -------------
        $display("");
        test_num = 10;
        $display("------------------ TEST 10 - RESET DURING PLAYBACK ------------------");
        restart_beep(8'd255, {128{1'b1}});
        next_bit;
        next_bit;
        next_bit;
        expect_state(1'bz, 1'b1, 7'd124, ANY_ACC, "10 playing, 3 bits in");
        rst = 1'b1;
        tick(3);
        expect_state(1'b0, 1'b1, 7'd127, 0, "10 silent during reset (tone still 1)");
        rst = 1'b0;
        t_start = $time;
        tick(3);
        expect_state(1'bz, 1'b1, 7'd127, ANY_ACC, "10 restarts at bit 127 after reset");
        @(posedge dut.carry);
        check(($time - t_start + 1) / 10 >= 1585 && ($time - t_start + 1) / 10 <= 1587, "10 first bit after reset is a full period");

        // ------------ Test 11 - Pitch change mid-beep ------------
        // plays 10 bits at pitch 62, then switches to 112 without restarting
        // skips the one mixed gap that spans the change, then checks 20 gaps at the new rate
        $display("");
        test_num = 11;
        $display("------------------ TEST 11 - PITCH CHANGE MID-BEEP -------------------");
        restart_beep(8'd64, 128'h0);
        for (i = 0; i < 10; i = i + 1) next_bit;
        expect_state(1'b0, 1'b1, 7'd117, ANY_ACC, "11 ten bits in at pitch 64");
        audio_pitch = 8'd112;
        // change without restarting
        @(posedge dut.carry);
        // first gap after the change is mixed, skip it
        t1 = $time;
        bad = 0;
        tick(3);
        prev_counter = dut.counter;
        for (i = 0; i < 20; i = i + 1) begin
            @(posedge dut.carry);
            t2 = $time;
            if ((t2 - t1) < 12500 || (t2 - t1) / 10 > 12501) bad = bad + 1;
            t1 = t2;
            tick(3);
            if (dut.counter !== ((prev_counter - 1) & 7'h7F)) bad = bad + 1;
            prev_counter = dut.counter;
        end
        check(bad == 0, "11 new rate, counter steps by exactly 1");
        check(dut.counter < 7'd117 && dut.counter > 7'd90, "11 no restart (counter kept going)");

        // ------------ Test 12 - Pattern change mid-beep ------------
        // while playing all zeros, it switches to all ones
        // within 2 cycles the pin must become Z with the counter unchanged.
        // confirms the pattern is read live and that changing it doesn't disturb playback
        $display("");
        test_num = 12;
        $display("------------------ TEST 12 - PATTERN CHANGE MID-BEEP ------------------");
        restart_beep(8'd64, 128'h0);
        next_bit;
        next_bit;
        tick(1000);
        expect_state(1'b0, 1'b1, 7'd125, ANY_ACC, "12 playing all-zeros");
        audio_pattern = {128{1'b1}};
        tick(2);
        expect_state(1'bz, 1'b1, 7'd125, ANY_ACC, "12 all-ones within 2 cycles, same counter");

        // ------------ Test 13 - Default CHIP-8 beep ------------
        // plays 00FF repeated at pitch 64
        // times three cycles of the square wave
        // each high stretch must be 2 ms
        $display("");
        test_num = 13;
        $display("------------------ TEST 13 - DEFAULT BEEP (00FF @ 64) ------------------");
        restart_beep(8'd64, {8{16'h00FF}});
        bad = 0;
        wait (aud_pwm === 1'bz);
        // start of the first high stretch
        t1 = $time;
        for (i = 0; i < 3; i = i + 1) begin
            wait (aud_pwm === 1'b0);
            if (($time - t1) < 1_999_000 || ($time - t1) > 2_001_000) bad = bad + 1; // 8 bits high = 2 ms
            wait (aud_pwm === 1'bz);
            t2 = $time;
            $display("     period %0d = %0d ns", i, t2 - t1);
            if ((t2 - t1) < 3_999_000 || (t2 - t1) > 4_001_000) bad = bad + 1; // 16 bits = 4ms
            t1 = t2;
        end
        check(bad == 0, "13 250 Hz square wave (4 ms period, 50% duty)");

        // ------------ Test 7 results -------------
        $display("");
        test_num = 7;
        $display("------------------ TEST 7 - OPEN_DRAIN MONITOR ----------------");
        check(drive_violations == 0, "7 aud_pwm never driven to 1 (or X)");

        // Final result display
        $display("");
        $display("----------------------------------------------------------------------------------------------");
        if (errors == 0)
            $display("PASS: audio - %0d checks", checks);
        else
            $display("FAIL: audio - %0d of %0d checks failed", errors, checks);

        // stops the simulation
        $finish;
    end

endmodule 