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

    // helper function to check stuff so I don't lose my mind writing if statements
    task expect_state;
        input exp_pwm;
        input exp_sd;
        input [7:0] exp_counter; // need 8 bits so I can introduce a don't care into this
        input [8*40-1:0] what;
        begin
            checks = checks + 1;
            if (aud_pwm !== exp_pwm || (exp_counter != 8'hFF && dut.counter !== exp_counter[6:0]) || aud_sd !== exp_sd) begin
                errors = errors + 1;
                $display("FAIL [%0s] pwm=%b (exp %b) counter=%0d (exp %0d) sd=%b (exp %b)", what, aud_pwm, exp_pwm, dut.counter, exp_counter, aud_sd, exp_sd);
            end else $display("ok   [%0s] pwm=%b (exp %b) counter=%0d (exp %0d) sd=%b (exp %b)", what, aud_pwm, exp_pwm, dut.counter, exp_counter, aud_sd, exp_sd);
        end
    endtask
endmodule 