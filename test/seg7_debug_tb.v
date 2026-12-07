// Tests:
// hex decoding: all 16 digit patterns are the right shapes
// digit mapping with pc = 0123, opcode = 4567
//               with pc = 39AB, opcode = CDEF
// AN is always one-cold
// DP lit only lit on AN4
// digits are scanned in order
// live update: a new opcode shows up within one sweep
// real refresh timing with the default REFRESH_BITS = 17
`timescale 1ns / 1ps
module seg7_debug_tb;
    localparam FAST_BITS = 2; // what to replace the refresh bits with so simulation doesn't take until the end of the world to finish
    localparam CYC_PER_DIGIT = 1 << FAST_BITS; // 32'd1 shifted in binary

    reg        clk = 1'b0;
    reg [15:0] pc = 16'h0000;
    reg [15:0] opcode = 16'h0000;
    wire [6:0] seg;
    wire       dp;
    wire [7:0] an;

    seg7_debug #(.REFRESH_BITS(FAST_BITS)) dut (
        .clk(clk),
        .pc(pc),
        .opcode(opcode),
        .seg(seg),
        .dp(dp),
        .an(an)
    );

    always #5 clk = ~clk;
    
    integer errors = 0;
    integer checks = 0;

    // ------------ helpers ------------

    // advances the clock n clock edges
    task tick;
        input integer n;
        begin
            repeat (n) @(posedge clk);
            #1; // so that we don't capture on the exact edge
        end
    endtask

    // generic check based on any condition
    task check;
        input cond;
        input [8*48-1:0] what;
        begin
            checks = checks + 1;
            if (!cond) begin
                errors = errors + 1;
                $display("FAIL [%0s]", what);
            end else $display("ok  [%0s]", what);
        end
    endtask

    // expect state function
    task expect_state;
        input exp_seg;
        input exp_dp;
        input exp_an;
        input [8*48-1:0] what;
        begin
            checks = checks + 1;
            if (exp_seg !== seg && exp_dp !== dp && exp_an !== an) begin
                errors = errors + 1;
                $display("FAIL [%0s]", what);
            end else begin
                $display("ok  [%0s]", what);
            end
        end
    endtask


    // AI-GENERATED
    // Reference table, written independently from the module:
    // which segments are ON for each hex digit, as {g,f,e,d,c,b,a}, active-HIGH.
    // (The module stores them active-low; comparing against ~this catches a
    // copy-paste error in either place.)
    function [6:0] seg_ref;
        input [3:0] h;
        case (h)
            4'h0: seg_ref = 7'b011_1111;  // a b c d e f
            4'h1: seg_ref = 7'b000_0110;  //   b c
            4'h2: seg_ref = 7'b101_1011;  // a b   d e   g
            4'h3: seg_ref = 7'b100_1111;  // a b c d     g
            4'h4: seg_ref = 7'b110_0110;  //   b c     f g
            4'h5: seg_ref = 7'b110_1101;  // a   c d   f g
            4'h6: seg_ref = 7'b111_1101;  // a   c d e f g
            4'h7: seg_ref = 7'b000_0111;  // a b c
            4'h8: seg_ref = 7'b111_1111;  // all
            4'h9: seg_ref = 7'b110_1111;  // a b c d   f g
            4'hA: seg_ref = 7'b111_0111;  // a b c   e f g
            4'hB: seg_ref = 7'b111_1100;  //     c d e f g   (b)
            4'hC: seg_ref = 7'b011_1001;  // a     d e f
            4'hD: seg_ref = 7'b101_1110;  //   b c d e   g   (d)
            4'hE: seg_ref = 7'b111_1001;  // a     d e f g
            4'hF: seg_ref = 7'b111_0001;  // a       e f g
        endcase
    endfunction

    // returns active digit
    function integer active_digit;
        input [7:0] a;
        integer d, zeros;
        begin
            active_digit = -1;
            zeros = 0;

            // which digit is lit
            for (d = 0; d < 8; d = d + 1) begin
                if (a[d] === 1'b0) begin
                    zeros = zeros + 1;
                    active_digit = d;
                end
            end

            // -1 if not one-cold
            if (zeros != 1 || ^a === 1'bx) active_digit = -1;
        end
    endfunction

    // returns the expected nibble
    function [3:0] expected_nibble;
        input integer d;
        reg [31:0] both;
        begin
            both = {pc, opcode};
            expected_nibble = both[d*4 +: 4];
        end
    endfunction

    // AI-GENERATED
    // Check every cycle for `cycles` cycles: one-cold AN, right pattern for the
    // lit digit, DP only on digit 4, digits in order. Returns bad-cycle count
    // in `bad` and a bitmask of which digits were seen in `seen`.
    task scan_check;
        input integer cycles;
        begin
            bad = 0;
            seen = 0;
            last_idx = -1;
            run_len = 0;
            first_run = 1'b1;   // the first digit we see may be partway through its time
            for (j = 0; j < cycles; j = j + 1) begin
                tick(1);
                idx = active_digit(an);
                if (idx < 0) begin
                    bad = bad + 1;
                    if (bad <= 5) $display("     cycle %0d: AN=%b is not one-cold", j, an);
                end else begin
                    seen = seen | (1 << idx);
                    if (seg !== ~seg_ref(expected_nibble(idx))) begin
                        bad = bad + 1;
                        if (bad <= 5) $display("     digit %0d shows seg=%b, exp %b (hex %h)",
                                               idx, seg, ~seg_ref(expected_nibble(idx)), expected_nibble(idx));
                    end
                    if (dp !== (idx == 4 ? 1'b0 : 1'b1)) begin
                        bad = bad + 1;
                        if (bad <= 5) $display("     digit %0d: dp=%b", idx, dp);
                    end
                    // order + dwell time: when the digit changes, it must be the next
                    // one up, and the previous one must have been lit for exactly
                    // CYC_PER_DIGIT cycles (except the partial first run)
                    if (last_idx >= 0 && idx != last_idx) begin
                        if (idx != (last_idx + 1) % 8) begin
                            bad = bad + 1;
                            if (bad <= 5) $display("     digit went %0d -> %0d", last_idx, idx);
                        end
                        if (!first_run && run_len != CYC_PER_DIGIT) begin
                            bad = bad + 1;
                            if (bad <= 5) $display("     digit %0d lit for %0d cycles", last_idx, run_len);
                        end
                        run_len = 0;
                        first_run = 1'b0;
                    end
                    run_len = run_len + 1;
                    last_idx = idx;
                end
            end
        end
    endtask

    integer i, j, bad, idx, last_idx, run_len, seen;
    reg     first_run;
    integer gap;
    time    t1, t2;

    // ------------ test sequence ------------
    initial begin
        $dumpfile("seg7_debug_tb.vcd");
        $dumpvars(0, clk, pc, opcode, seg, dp, an);

        tick(2); // let the output registers load

        // ------------ Test 1 - Mapping, pc=0123 opcode=4567 ------------
        $display("");
        $display("------------------ TEST 1 - MAPPING 0123.4567 ------------------");
        pc = 16'h0123;
        opcode = 16'h4567;
        tick(1);
        scan_check(3 * 8 * CYC_PER_DIGIT); // 3 full sweeps
        check(bad == 0, "2 every cycle shows the right digit");
        check(seen == 8'hFF, "2 all 8 digits were lit"); 

        // ------------ Test 2 - Mapping , pc=89AB opcode=CDEF ------------
        $display("");
        $display("------------------ TEST 2 - MAPPING 89AB.CDEF ------------------");
        pc = 16'h89AB;
        opcode = 16'hCDEF;
        tick(1);
        scan_check(3 * 8 * CYC_PER_DIGIT); // 3 full sweeps
        check(bad == 0, "2 every cycle shows the right digit");
        check(seen == 8'hFF, "2 all 8 digits were lit");

        // ------------- Test 3 - Live update -------------
        $display("");
        $display("------------------ TEST 3 - LIVE UPDATE ------------------");
        pc = 16'hBEEF;
        opcode = 16'h00E0;
        tick(1);
        scan_check(8 * CYC_PER_DIGIT + 2);
        check(bad == 0, "3 new values show within one sweep");
        check(seen == 8'hFF, "3 all 8 digits were lit");

        // Final result display
        $display("");
        $display("----------------------------------------------------------------------------------------------");
        if (errors == 0)
            $display("PASS: seg7_debug - %0d checks", checks);
        else
            $display("FAIL: seg7_debug - %0d of %0d checks failed", errors, checks);

        // stops the simulation
        $finish;
    end

endmodule