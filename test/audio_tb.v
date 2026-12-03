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

    // ------------ Test Sequence ------------
    integer k, i;
    real rate;
    integer expected_pitch_rom;
    initial begin
        $dumpfile("audio_tb.vcd");
        $dumpvars(0, audio_tb);

        // ------------ Test 1 - Reset ------------
        $display("------------------ TEST 1 - RESET ------------------");
        repeat (10) @(posedge clk);
        rst = 1'b1;
        expect_state(1'b0, 1'b1, 8'd127, 0, "1 test reset");
        rst = 1'b0;

        // ------------ Test 2 - ROM file integrity ------------
        $display("");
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
        $display("------------------ TEST 3 - BIT TIMING ------------------");
        audio_pitch <= 8'h40; //64
        tone = 1'b1;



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