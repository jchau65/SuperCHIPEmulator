// sd card initialization and cmd17 512-byte block reader
// runs cmd0 -> cmd8 -> cmd55/acmd41 -> cmd58 card initialization, switches to
// fast spi clock, and streams 512-byte sectors for requested lba addresses
// ai usage statement - ai was used for this piece of code. it was tested and verified
// against a working emulator and manually looked through to confirm no errors

module sd_controller (
    // clock, reset, and card status outputs
    input  wire        clk,          // 100 mhz system clock
    input  wire        sys_rst_n,    // active-low synchronous reset
    output reg         card_ready,   // asserted high once cmd58 block mode init succeeds

    // sector read command interface (driven by sd_bootloader)
    input  wire        read_start,   // 1-cycle pulse to read 512-byte sector at target_lba
    input  wire [31:0] target_lba,   // 512-byte block address to read via cmd17
    output reg         sector_busy,  // high while a cmd17 sector read is active
    output reg         data_byte_en, // 1-cycle pulse when a payload byte is valid on data_byte
    output reg  [9:0]  data_byte_idx,// byte index (0..511) within the current 512-byte sector
    output reg  [7:0]  data_byte,    // payload byte read from the sd card
    output reg         sector_done,  // 1-cycle pulse when a 512-byte sector + crc finishes

    // spi_master byte interface
    output reg         init_mode,    // 1'b1 during init, 1'b0 after cmd58 succeeds
    output reg         spi_start,    // 1-cycle pulse to start an 8-bit spi transfer
    output reg  [7:0]  spi_tx_byte,  // byte sent to spi_master
    input  wire        spi_busy,     // high while spi_master is shifting a byte
    input  wire [7:0]  spi_rx_byte,  // byte received from spi_master
    output reg         sd_cs_n,      // active-low sd card chip select
    output wire        sd_reset      // active-low sd slot reset tied low for nexys a7-100t
);

    // keep microsd slot active/unreset on nexys a7-100t
    assign sd_reset = 1'b0;

    // sd controller fsm state encodings
    localparam [4:0]
        ST_IDLE         = 5'd0,  // wait for sys_rst_n release edge
        ST_DUMMY_CLK    = 5'd1,  // clock 10 x 0xff (80 sclk edges) with cs high
        ST_CMD_RUN      = 5'd2,  // send 6-byte command, poll r1, read r3/r7 tail, release cs
        ST_CMD0_CHK     = 5'd3,  // verify cmd0 r1 == 0x01 and launch cmd8
        ST_CMD8_CHK     = 5'd4,  // verify cmd8 sd v2 + 0x1aa echo and start acmd41
        ST_ACMD41_SEND  = 5'd5,  // send cmd55 prefix before acmd41
        ST_ACMD41_CHK   = 5'd6,  // loop cmd55/acmd41 until r1 == 0x00, then send cmd58
        ST_CMD58_CHK    = 5'd7,  // verify ocr ccs bit 30, enable fast spi, assert card_ready
        ST_CMD17_SEND   = 5'd8,  // send cmd17 (0x51) + 4-byte target_lba + dummy crc with cs low
        ST_CMD17_R1     = 5'd9,  // poll cmd17 r1 == 0x00 with cs low
        ST_CMD17_TOKEN  = 5'd10, // wait for 0xfe data start token with cs low
        ST_CMD17_DATA   = 5'd11, // clock 512 sector bytes and emit data_byte_en/data_byte
        ST_CMD17_CRC    = 5'd12, // clock 2 trailing crc bytes with cs low
        ST_CMD17_FINISH = 5'd13; // raise sd_cs_n high, clock 1 cleanup byte, pulse sector_done

    // command framing, response, retry, and sector counters
    reg [4:0]  state;                // current sd_controller state
    reg [4:0]  next_state_after_cmd; // target state after st_cmd_run completes
    reg [7:0]  cmd_idx;              // command byte (cmd0=0x40, cmd8=0x48, cmd55=0x77, acmd41=0x69, cmd58=0x7a)
    reg [31:0] cmd_arg;              // 32-bit command argument sent msb-first
    reg [7:0]  cmd_crc;              // command crc byte (0x95 for cmd0, 0x87 for cmd8, 0xff otherwise)
    reg [3:0]  cmd_step;             // tracks byte/poll/tail/cleanup sub-steps
    reg [2:0]  extra_bytes;          // number of trailing bytes after r1 (0 or 4)
    reg [2:0]  extra_cnt;            // counts trailing bytes received so far
    reg [7:0]  poll_cnt;             // counts r1 poll retries before timeout reset
    reg [15:0]  acmd41_tries;         // counts acmd41 initialization retries
    reg [7:0]  r1_resp;              // captured 8-bit r1 response
    reg [31:0] r3_r7_resp;           // captured 32-bit r3/r7 response
    reg [3:0]  dummy_cnt;            // counts 0xff dummy bytes during startup
    reg [9:0]  sec_byte_cnt;         // counts 1..512 bytes inside st_cmd17_data
    reg        sys_rst_n_prev;       // previous sys_rst_n sample for 0 -> 1 edge detect
    reg [31:0] latched_lba;          // latched block address for active cmd17 read

    // synchronous initialization and cmd17 block-read state machine
    always @(posedge clk) begin
        // default 1-cycle strobes low each clock cycle
        spi_start    <= 1'b0;
        data_byte_en <= 1'b0;
        sector_done  <= 1'b0;

        if (!sys_rst_n) begin
            // reset all controller registers and deselect chip select
            state                <= ST_IDLE;
            next_state_after_cmd <= ST_IDLE;
            cmd_idx              <= 8'h40;
            cmd_arg              <= 32'd0;
            cmd_crc              <= 8'h95;
            cmd_step             <= 4'd0;
            extra_bytes          <= 3'd0;
            extra_cnt            <= 3'd0;
            poll_cnt             <= 8'd0;
            acmd41_tries         <= 16'd0;
            r1_resp              <= 8'hff;
            r3_r7_resp           <= 32'd0;
            dummy_cnt            <= 4'd0;
            sec_byte_cnt         <= 10'd0;
            sys_rst_n_prev       <= 1'b0;
            latched_lba          <= 32'd0;
            card_ready           <= 1'b0;
            sector_busy          <= 1'b0;
            data_byte_idx        <= 10'd0;
            data_byte            <= 8'd0;
            init_mode            <= 1'b1;
            spi_tx_byte          <= 8'hff;
            sd_cs_n              <= 1'b1;
        end else begin
            // track previous reset value to detect reset release edge (0 -> 1)
            sys_rst_n_prev <= sys_rst_n;

            case (state)
                // st_idle: hold cs high and wait for reset release edge to begin init
                ST_IDLE: begin
                    sd_cs_n     <= 1'b1;
                    init_mode   <= 1'b1;
                    card_ready  <= 1'b0;
                    sector_busy <= 1'b0;
                    if (!sys_rst_n_prev && sys_rst_n) begin
                        dummy_cnt <= 4'd0;
                        state     <= ST_DUMMY_CLK;
                    end
                end

                // st_dummy_clk: send 10 x 0xff (80 sclk cycles) with cs high, then send cmd0
                ST_DUMMY_CLK: begin
                    sd_cs_n <= 1'b1;
                    if (!spi_busy && !spi_start) begin
                        if (dummy_cnt < 4'd10) begin
                            spi_tx_byte <= 8'hff;
                            spi_start   <= 1'b1;
                            dummy_cnt   <= dummy_cnt + 4'd1;
                        end else begin
                            // cmd0 (0x40, crc 0x95): resets sd card into spi idle state (r1 = 0x01)
                            cmd_idx              <= 8'h40;
                            cmd_arg              <= 32'h0000_0000;
                            cmd_crc              <= 8'h95;
                            extra_bytes          <= 3'd0;
                            cmd_step             <= 4'd0;
                            poll_cnt             <= 8'd0;
                            next_state_after_cmd <= ST_CMD0_CHK;
                            state                <= ST_CMD_RUN;
                        end
                    end
                end

                // st_cmd_run: frames 6-byte command, polls r1, reads extra r3/r7 bytes, releases cs
                ST_CMD_RUN: begin
                    if (!spi_busy && !spi_start) begin
                        case (cmd_step)
                            4'd0: begin sd_cs_n <= 1'b0; spi_tx_byte <= cmd_idx;        spi_start <= 1'b1; cmd_step <= 4'd1; end
                            4'd1: begin                 spi_tx_byte <= cmd_arg[31:24]; spi_start <= 1'b1; cmd_step <= 4'd2; end
                            4'd2: begin                 spi_tx_byte <= cmd_arg[23:16]; spi_start <= 1'b1; cmd_step <= 4'd3; end
                            4'd3: begin                 spi_tx_byte <= cmd_arg[15:8];  spi_start <= 1'b1; cmd_step <= 4'd4; end
                            4'd4: begin                 spi_tx_byte <= cmd_arg[7:0];   spi_start <= 1'b1; cmd_step <= 4'd5; end
                            4'd5: begin                 spi_tx_byte <= cmd_crc;        spi_start <= 1'b1; poll_cnt <= 8'd0; cmd_step <= 4'd6; end
                            4'd6: begin
                                spi_tx_byte <= 8'hff;
                                spi_start   <= 1'b1;
                                cmd_step    <= 4'd7;
                            end
                            4'd7: begin
                                if (spi_rx_byte[7] == 1'b0) begin
                                    r1_resp   <= spi_rx_byte;
                                    extra_cnt <= 3'd0;
                                    cmd_step  <= (extra_bytes != 3'd0) ? 4'd8 : 4'd9;
                                end else if (poll_cnt >= 8'd32) begin
                                    sd_cs_n              <= 1'b1;
                                    cmd_idx              <= 8'h40;
                                    cmd_arg              <= 32'h0000_0000;
                                    cmd_crc              <= 8'h95;
                                    extra_bytes          <= 3'd0;
                                    cmd_step             <= 4'd0;
                                    next_state_after_cmd <= ST_CMD0_CHK;
                                end else begin
                                    poll_cnt <= poll_cnt + 8'd1;
                                    cmd_step <= 4'd6;
                                end
                            end
                            4'd8: begin
                                spi_tx_byte <= 8'hff;
                                spi_start   <= 1'b1;
                                cmd_step    <= 4'd10;
                            end
                            4'd10: begin
                                r3_r7_resp <= {r3_r7_resp[23:0], spi_rx_byte};
                                if (extra_cnt + 3'd1 < extra_bytes) begin
                                    extra_cnt <= extra_cnt + 3'd1;
                                    cmd_step  <= 4'd8;
                                end else begin
                                    cmd_step <= 4'd9;
                                end
                            end
                            4'd9: begin
                                sd_cs_n     <= 1'b1;
                                spi_tx_byte <= 8'hff;
                                spi_start   <= 1'b1;
                                cmd_step    <= 4'd11;
                            end
                            4'd11: begin
                                state <= next_state_after_cmd;
                            end
                            default: cmd_step <= 4'd0;
                        endcase
                    end
                end

                // st_cmd0_chk: verifies r1 == 0x01, then sends cmd8 (0x48) for sd v2 + 0x1aa check
                ST_CMD0_CHK: begin
                    if (r1_resp == 8'h01) begin
                        // cmd8 (0x48, arg 0x000001aa, crc 0x87): checks sd v2 voltage window and echoes 0x1aa
                        cmd_idx              <= 8'h48;
                        cmd_arg              <= 32'h0000_01aa;
                        cmd_crc              <= 8'h87;
                        extra_bytes          <= 3'd4;
                        cmd_step             <= 4'd0;
                        poll_cnt             <= 8'd0;
                        next_state_after_cmd <= ST_CMD8_CHK;
                        state                <= ST_CMD_RUN;
                    end else begin
                        dummy_cnt <= 4'd0;
                        state     <= ST_DUMMY_CLK;
                    end
                end

                // st_cmd8_chk: confirms 0x1aa echo and starts acmd41 initialization loop
                ST_CMD8_CHK: begin
                    if (r1_resp == 8'h01 && r3_r7_resp[11:0] == 12'h1aa) begin
                        acmd41_tries <= 16'd0;
                        state        <= ST_ACMD41_SEND;
                    end else begin
                        dummy_cnt <= 4'd0;
                        state     <= ST_DUMMY_CLK;
                    end
                end

                // st_acmd41_send: sends cmd55 (0x77) prefix before acmd41
                ST_ACMD41_SEND: begin
                    // cmd55 (0x77): announces next command is an application-specific command (acmd41)
                    cmd_idx              <= 8'h77;
                    cmd_arg              <= 32'h0000_0000;
                    cmd_crc              <= 8'hff;
                    extra_bytes          <= 3'd0;
                    cmd_step             <= 4'd0;
                    poll_cnt             <= 8'd0;
                    next_state_after_cmd <= ST_ACMD41_CHK;
                    state                <= ST_CMD_RUN;
                end

                // st_acmd41_chk: sends acmd41 (0x69, hcs=1), retries while idle, or sends cmd58 (0x7a) when ready
                ST_ACMD41_CHK: begin
                    if (cmd_idx == 8'h77 && r1_resp <= 8'h01) begin
                        // acmd41 (0x69, arg 0x40000000): initializes card with hcs=1 for sdhc/sdxc block mode
                        cmd_idx              <= 8'h69;
                        cmd_arg              <= 32'h4000_0000;
                        cmd_crc              <= 8'hff;
                        extra_bytes          <= 3'd0;
                        cmd_step             <= 4'd0;
                        poll_cnt             <= 8'd0;
                        next_state_after_cmd <= ST_ACMD41_CHK;
                        state                <= ST_CMD_RUN;
                    end else if (cmd_idx == 8'h69 && r1_resp == 8'h00) begin
                        // cmd58 (0x7a): reads 32-bit ocr register to check ccs (bit 30) block addressing
                        cmd_idx              <= 8'h7a;
                        cmd_arg              <= 32'h0000_0000;
                        cmd_crc              <= 8'hff;
                        extra_bytes          <= 3'd4;
                        cmd_step             <= 4'd0;
                        poll_cnt             <= 8'd0;
                        next_state_after_cmd <= ST_CMD58_CHK;
                        state                <= ST_CMD_RUN;
                    end else if (cmd_idx == 8'h69 && r1_resp == 8'h01 && acmd41_tries < 16'd30000) begin
                        acmd41_tries <= acmd41_tries + 16'd1;
                        state        <= ST_ACMD41_SEND;
                    end else begin
                        dummy_cnt <= 4'd0;
                        state     <= ST_DUMMY_CLK;
                    end
                end

                // st_cmd58_chk: checks ocr ccs bit 30, switches to 12.5 mhz spi, and waits for read_start
                ST_CMD58_CHK: begin
                    if (r1_resp == 8'h00 && r3_r7_resp[30] == 1'b1) begin
                        init_mode   <= 1'b0;
                        card_ready  <= 1'b1;
                        sector_busy <= 1'b0;
                        if (read_start) begin
                            latched_lba <= target_lba;
                            cmd_step    <= 4'd0;
                            sector_busy <= 1'b1;
                            state       <= ST_CMD17_SEND;
                        end
                    end else begin
                        dummy_cnt <= 4'd0;
                        state     <= ST_DUMMY_CLK;
                    end
                end

                // st_cmd17_send: sends cmd17 (0x51) + 4-byte latched_lba + dummy crc while holding cs low
                ST_CMD17_SEND: begin
                    sd_cs_n <= 1'b0;
                    if (!spi_busy && !spi_start) begin
                        case (cmd_step)
                            // cmd17 (0x51): reads a single 512-byte sector at 32-bit lba latched_lba
                            4'd0: begin spi_tx_byte <= 8'h51;              spi_start <= 1'b1; cmd_step <= 4'd1; end
                            4'd1: begin spi_tx_byte <= latched_lba[31:24]; spi_start <= 1'b1; cmd_step <= 4'd2; end
                            4'd2: begin spi_tx_byte <= latched_lba[23:16]; spi_start <= 1'b1; cmd_step <= 4'd3; end
                            4'd3: begin spi_tx_byte <= latched_lba[15:8];  spi_start <= 1'b1; cmd_step <= 4'd4; end
                            4'd4: begin spi_tx_byte <= latched_lba[7:0];   spi_start <= 1'b1; cmd_step <= 4'd5; end
                            4'd5: begin spi_tx_byte <= 8'hff;               spi_start <= 1'b1; cmd_step <= 4'd6; end
                            4'd6: begin
                                poll_cnt <= 8'd0;
                                state    <= ST_CMD17_R1;
                            end
                            default: cmd_step <= 4'd0;
                        endcase
                    end
                end

                // st_cmd17_r1: polls for cmd17 r1 == 0x00 before waiting for data token
                ST_CMD17_R1: begin
                    sd_cs_n <= 1'b0;
                    if (!spi_busy && !spi_start) begin
                        if (spi_rx_byte[7] == 1'b0) begin
                            r1_resp <= spi_rx_byte;
                            if (spi_rx_byte == 8'h00) begin
                                state <= ST_CMD17_TOKEN;
                            end else begin
                                sd_cs_n     <= 1'b1;
                                sector_busy <= 1'b0;
                                card_ready  <= 1'b0;
                                dummy_cnt   <= 4'd0;
                                state       <= ST_DUMMY_CLK;
                            end
                        end else begin
                            spi_tx_byte <= 8'hff;
                            spi_start   <= 1'b1;
                            poll_cnt    <= poll_cnt + 8'd1;
                        end
                    end
                end

                // st_cmd17_token: waits for 0xfe data start token with cs held low
                ST_CMD17_TOKEN: begin
                    sd_cs_n <= 1'b0;
                    if (!spi_busy && !spi_start) begin
                        if (spi_rx_byte == 8'hfe) begin
                            sec_byte_cnt <= 10'd0;
                            state        <= ST_CMD17_DATA;
                        end else begin
                            spi_tx_byte <= 8'hff;
                            spi_start   <= 1'b1;
                        end
                    end
                end

                // st_cmd17_data: clocks 512 sector bytes and pulses data_byte_en for each byte
                ST_CMD17_DATA: begin
                    sd_cs_n <= 1'b0;
                    if (!spi_busy && !spi_start) begin
                        if (sec_byte_cnt == 10'd0) begin
                            spi_tx_byte  <= 8'hff;
                            spi_start    <= 1'b1;
                            sec_byte_cnt <= 10'd1;
                        end else begin
                            data_byte_en  <= 1'b1;
                            data_byte_idx <= sec_byte_cnt - 10'd1;
                            data_byte     <= spi_rx_byte;

                            if (sec_byte_cnt < 10'd512) begin
                                spi_tx_byte  <= 8'hff;
                                spi_start    <= 1'b1;
                                sec_byte_cnt <= sec_byte_cnt + 10'd1;
                            end else begin
                                sec_byte_cnt <= 10'd0;
                                state        <= ST_CMD17_CRC;
                            end
                        end
                    end
                end

                // st_cmd17_crc: clocks out the 2 trailing crc bytes while keeping cs low
                ST_CMD17_CRC: begin
                    sd_cs_n <= 1'b0;
                    if (!spi_busy && !spi_start) begin
                        spi_tx_byte <= 8'hff;
                        spi_start   <= 1'b1;
                        if (sec_byte_cnt == 10'd1) begin
                            sec_byte_cnt <= 10'd0;
                            state        <= ST_CMD17_FINISH;
                        end else begin
                            sec_byte_cnt <= sec_byte_cnt + 10'd1;
                        end
                    end
                end

                // st_cmd17_finish: releases cs, clocks 1 cleanup byte, pulses sector_done,
                // and returns to st_cmd58_chk to await the next read_start request
                ST_CMD17_FINISH: begin
                    sd_cs_n <= 1'b1;
                    if (!spi_busy && !spi_start) begin
                        spi_tx_byte <= 8'hff;
                        spi_start   <= 1'b1;
                        sector_done <= 1'b1;
                        sector_busy <= 1'b0;
                        state       <= ST_CMD58_CHK;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
