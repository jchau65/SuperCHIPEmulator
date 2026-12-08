// clock and frame-pacing generator for chip-8 / xo-chip on nexys a7-100t
// derives tick_fsm, 60 hz timer tick_en_60hz, and per-frame instruction budget
// gating (tick_en_instr) driven by rom_ipf once load_done is asserted

module clk_gen #(
    parameter integer CLK_HZ          = 100_000_000, // nexys a7-100t 100 mhz system clock
    parameter integer FSM_HZ          = 1_000_000,   // 1 mhz cpu fsm clock (100 clocks per tick_fsm)
    parameter integer FRAME_HZ        = 60           // 60 hz display/timer frame rate
)(
    input  wire        clk,            // 100 mhz board clock
    input  wire        sys_rst_n,      // active-low synchronous reset
    input  wire        load_done,      // enables instruction stepping once rom is loaded
    input  wire [15:0] rom_ipf,        // target instructions per frame (e.g. 20, 500..1000)
    output reg         tick_fsm,       // cpu fsm clock output
    output reg         tick_en_instr,  // high when current fsm cycle may step an instruction
    output reg         tick_en_60hz    // 1-cycle pulse at 60 hz for delay/sound timers
);

    localparam integer FSM_HALF_DIV   = (CLK_HZ / (2 * FSM_HZ)) > 0 ? (CLK_HZ / (2 * FSM_HZ)) : 1;
    localparam integer FRAME_DIV_MAX  = (CLK_HZ / FRAME_HZ) > 0 ? (CLK_HZ / FRAME_HZ) : 1;

    reg [31:0] fsm_div_cnt;
    reg [31:0] frame_div_cnt;
    reg [15:0] ipf_used_in_frame;
    reg        tick_fsm_prev;

    // generate 100 mhz-synchronous 60 hz frame pulse and track per-frame ipf budget
    always @(posedge clk) begin
        tick_en_60hz <= 1'b0;

        if (!sys_rst_n || !load_done) begin
            frame_div_cnt     <= 32'd0;
            ipf_used_in_frame <= 16'd0;
            tick_en_instr     <= 1'b0;
            tick_fsm_prev     <= 1'b0;
        end else begin
            tick_fsm_prev <= tick_fsm;

            // 60 hz frame boundary counter
            if (frame_div_cnt >= FRAME_DIV_MAX - 1) begin
                frame_div_cnt     <= 32'd0;
                tick_en_60hz      <= 1'b1;
                ipf_used_in_frame <= 16'd0;
            end else begin
                frame_div_cnt <= frame_div_cnt + 32'd1;
            end

            // count each rising edge of tick_fsm that steps an instruction
            if (~tick_fsm_prev && tick_fsm && tick_en_instr) begin
                if (ipf_used_in_frame < 16'hffff)
                    ipf_used_in_frame <= ipf_used_in_frame + 16'd1;
            end

            // allow instruction stepping while load_done is high and frame ipf budget remains
            tick_en_instr <= load_done && (ipf_used_in_frame < rom_ipf);
        end
    end

    // generate divided tick_fsm clock from 100 mhz clk
    always @(posedge clk) begin
        if (!sys_rst_n) begin
            fsm_div_cnt <= 32'd0;
            tick_fsm    <= 1'b0;
        end else if (fsm_div_cnt >= FSM_HALF_DIV - 1) begin
            fsm_div_cnt <= 32'd0;
            tick_fsm    <= ~tick_fsm;
        end else begin
            fsm_div_cnt <= fsm_div_cnt + 32'd1;
        end
    end

endmodule