`timescale 1ns/1ps

// testbench for clk_gen in pure verilog
// verifies reset behavior, instruction gating while !load_done, per-frame rom_ipf
// budgeting (e.g. 20 ipf vs 500 ipf), and 60 hz timer tick generation

module clk_gen_tb;
    localparam SIM_CLK_HZ   = 12_000;
    localparam SIM_FSM_HZ   = 3_000;
    localparam SIM_FRAME_HZ = 60;

    reg         clk;
    reg         sys_rst_n;
    reg         load_done;
    reg  [15:0] rom_ipf;
    wire        tick_fsm;
    wire        tick_en_instr;
    wire        tick_en_60hz;

    reg         tick_fsm_prev;
<<<<<<< Updated upstream
    reg         tick_60_prev;  // tick_en_60hz is held for a whole tick_fsm period, so count its rising edges
    integer     instr_en_cnt;
    integer     frame_60hz_cnt;
=======
    reg  [15:0] instr_en_cnt;
    reg  [15:0] frame_60hz_cnt;
>>>>>>> Stashed changes

    clk_gen #(
        .CLK_HZ(SIM_CLK_HZ),
        .FSM_HZ(SIM_FSM_HZ),
        .FRAME_HZ(SIM_FRAME_HZ)
    ) uut (
        .clk(clk),
        .sys_rst_n(sys_rst_n),
        .load_done(load_done),
        .cpu_fetch(1'b1),     // count every enabled tick_fsm edge, as if the cpu is always ready to fetch
        .rom_ipf(rom_ipf),
        .tick_fsm(tick_fsm),
        .tick_en_instr(tick_en_instr),
        .tick_en_60hz(tick_en_60hz)
    );

    // 100 mhz reference clock generator (10 ns period)
    always #5 clk = ~clk;

    // count rising tick_fsm edges with tick_en_instr high and count 60 hz pulses
    always @(posedge clk) begin
        if (!sys_rst_n) begin
<<<<<<< Updated upstream
            tick_fsm_prev <= 1'b0;
            tick_60_prev  <= 1'b0;
            instr_en_cnt  <= 0;
            frame_60hz_cnt <= 0;
=======
            tick_fsm_prev  <= 1'b0;
            instr_en_cnt   <= 16'd0;
            frame_60hz_cnt <= 16'd0;
>>>>>>> Stashed changes
        end else begin
            tick_fsm_prev <= tick_fsm;
            tick_60_prev  <= tick_en_60hz;
            if (~tick_fsm_prev && tick_fsm && tick_en_instr)
<<<<<<< Updated upstream
                instr_en_cnt <= instr_en_cnt + 1;
            if (tick_en_60hz && ~tick_60_prev)
                frame_60hz_cnt <= frame_60hz_cnt + 1;
=======
                instr_en_cnt <= instr_en_cnt + 16'd1;
            if (tick_en_60hz)
                frame_60hz_cnt <= frame_60hz_cnt + 16'd1;
>>>>>>> Stashed changes
        end
    end

    // test hold-off before load_done, ipf budget enforcement, and 60 hz rollover
    initial begin
        clk            = 1'b0;
        sys_rst_n      = 1'b0;
        load_done      = 1'b0;
        rom_ipf        = 16'd20;
        tick_fsm_prev  = 1'b0;
        instr_en_cnt   <= 16'd0;
        frame_60hz_cnt <= 16'd0;

        repeat (6) @(posedge clk);
        sys_rst_n <= 1'b1;

        // while !load_done, tick_en_instr must stay low
        repeat (40) @(posedge clk);
        if (tick_en_instr !== 1'b0) begin
            $display("fail: tick_en_instr should be 0 while !load_done");
            $stop;
        end

        // assert load_done with rom_ipf = 20 and wait through one 60 hz frame
        @(posedge clk);
<<<<<<< Updated upstream
        load_done <= 1'b1;
        instr_en_cnt <= 0;
        wait (tick_en_60hz == 1'b0);
        wait (tick_en_60hz == 1'b1);
        repeat (2) @(posedge clk); // let the edge counters above catch up
        if (instr_en_cnt > 20) begin
=======
        load_done    <= 1'b1;
        instr_en_cnt <= 16'd0;
        wait (tick_en_60hz == 1'b1);
        @(posedge clk);
        if (instr_en_cnt > 16'd20) begin
>>>>>>> Stashed changes
            $display("fail: exceeded rom_ipf budget of 20 (got=%0d)", instr_en_cnt);
            $stop;
        end

        // test high-ipf setting (500 ipf) across another 60 hz frame
        rom_ipf      <= 16'd500;
<<<<<<< Updated upstream
        instr_en_cnt <= 0;
        wait (tick_en_60hz == 1'b0);
        wait (tick_en_60hz == 1'b1);
        repeat (2) @(posedge clk); // let the edge counters above catch up
        if (frame_60hz_cnt < 2) begin
=======
        instr_en_cnt <= 16'd0;
        wait (tick_en_60hz == 1'b1);
        @(posedge clk);
        if (frame_60hz_cnt < 16'd2) begin
>>>>>>> Stashed changes
            $display("fail: expected at least two 60hz ticks (got=%0d)", frame_60hz_cnt);
            $stop;
        end

        $display("pass: clk_gen_tb (frame1_instr=%0d, frame_60hz_cnt=%0d)", instr_en_cnt, frame_60hz_cnt);
        $finish;
    end
endmodule