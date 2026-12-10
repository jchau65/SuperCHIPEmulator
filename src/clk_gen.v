// clock and frame-pacing generator for chip-8 / xo-chip on nexys a7-100t
// derives tick_fsm, 60 hz timer tick_en_60hz, and per-frame instruction budget
// gating (tick_en_instr) driven by rom_ipf once load_done is asserted
//
// The CPU is clocked by tick_fsm (1 MHz, made here from the 100 MHz clk), so every
// signal it samples must be stable around tick_fsm's RISING edge:
//   - tick_en_instr and tick_en_60hz only change on the clk edge where tick_fsm FALLS,
//     so each one is held for exactly one full tick_fsm period and the CPU sees it
//     exactly once. (A 1-clk 60 Hz pulse would be missed by the CPU ~99% of the time.)
//   - instructions are counted on the clk edge where tick_fsm RISES, and only when the
//     CPU is actually waiting to fetch (cpu_fetch = CPU dbg_cycle_done). Counting every
//     tick_fsm edge would charge 3+ FSM steps per instruction against rom_ipf.

module clk_gen #(
    parameter integer CLK_HZ          = 100_000_000, // nexys a7-100t 100 mhz system clock
    parameter integer FSM_HZ          = 1_000_000,   // 1 mhz cpu fsm clock (100 clocks per tick_fsm)
    parameter integer FRAME_HZ        = 60           // 60 hz display/timer frame rate
)(
    input  wire        clk,            // 100 mhz board clock
    input  wire        sys_rst_n,      // active-low synchronous reset
    input  wire        load_done,      // enables instruction stepping once rom is loaded
    input  wire [15:0] rom_ipf,        // target instructions per frame (e.g. 20, 500..1000)
    input  wire        cpu_fetch,      // 1 while the cpu is waiting for tick_en_instr to fetch (cpu dbg_cycle_done)
    input  wire        freeze_cpu,     // freeze cpu while held high
    output reg         tick_fsm = 1'b0, // cpu fsm clock output (free-running, so the cpu still gets clock edges during reset)
    output reg         tick_en_instr,  // high when current fsm cycle may step an instruction
    output reg         tick_en_60hz    // high for one tick_fsm period at 60 hz for delay/sound timers
);

    localparam integer FSM_HALF_DIV   = (CLK_HZ / (2 * FSM_HZ)) > 0 ? (CLK_HZ / (2 * FSM_HZ)) : 1;
    localparam integer FRAME_DIV_MAX  = (CLK_HZ / FRAME_HZ) > 0 ? (CLK_HZ / FRAME_HZ) : 1;

    reg [31:0] fsm_div_cnt = 32'd0;
    reg [31:0] frame_div_cnt;
    reg [15:0] ipf_used_in_frame;
    reg        frame_pending;      // a 60 hz boundary passed, not yet handed to the cpu

    // tick_fsm toggles on this clk edge
    wire fsm_toggle = (fsm_div_cnt >= FSM_HALF_DIV - 1);
    wire fsm_rise   = fsm_toggle && !tick_fsm;   // cpu clocks right after this edge
    wire fsm_fall   = fsm_toggle &&  tick_fsm;   // safe moment to change cpu inputs

    // the cpu starts an instruction on this tick_fsm rising edge
    wire instr_step = fsm_rise && tick_en_instr && cpu_fetch;
    wire frame_edge = (frame_div_cnt >= FRAME_DIV_MAX - 1);

    // generate divided tick_fsm clock from 100 mhz clk
    // NOT reset by sys_rst_n: the cpu uses synchronous resets clocked by tick_fsm,
    // so tick_fsm has to keep running while reset is held or the cpu never resets
    always @(posedge clk) if (!freeze_cpu) begin
        if (fsm_toggle) begin
            fsm_div_cnt <= 32'd0;
            tick_fsm    <= ~tick_fsm;
        end else begin
            fsm_div_cnt <= fsm_div_cnt + 32'd1;
        end
    end

    // 60 hz frame boundary, per-frame ipf budget, and the cpu enables
    always @(posedge clk) begin
        if (!sys_rst_n || !load_done) begin
            frame_div_cnt     <= 32'd0;
            ipf_used_in_frame <= 16'd0;
            frame_pending     <= 1'b0;
            tick_en_instr     <= 1'b0;
            tick_en_60hz      <= 1'b0;
        end else begin
            // 60 hz frame boundary counter; a new frame refills the instruction budget
            if (frame_edge) begin
                frame_div_cnt     <= 32'd0;
                frame_pending     <= 1'b1;
                ipf_used_in_frame <= instr_step ? 16'd1 : 16'd0;
            end else begin
                if (fsm_div_cnt >= FSM_HALF_DIV - 1 && tick_fsm) begin
                    tick_en_60hz      <= 1'b0;
                end
                frame_div_cnt <= frame_div_cnt + 32'd1;
                if (instr_step && ipf_used_in_frame != 16'hffff)
                    ipf_used_in_frame <= ipf_used_in_frame + 16'd1;
            end

            // update the cpu enables only mid-period (tick_fsm falling)
            if (fsm_fall) begin
                tick_en_instr <= (ipf_used_in_frame < rom_ipf);
                tick_en_60hz  <= frame_pending || frame_edge;
                frame_pending <= 1'b0; // handed over now (overrides the set above if frame_edge is this cycle)
            end
        end
    end

endmodule
