// spi mode 0 byte shift engine for sd_controller
// converts parallel tx_byte into serial msb-first bits on sd_mosi and shifts
// incoming sd_miso bits into rx_byte with a 1-cycle byte_done pulse

module spi_master (
    // clock, reset, and clock speed mode
    input  wire       clk,         // 100 mhz system clock
    input  wire       sys_rst_n,   // active-low synchronous reset
    input  wire       init_mode,   // 1'b1 selects 200 khz init clock, 1'b0 selects 12.5 mhz read clock

    // byte-level handshake interface with sd_controller
    input  wire       tx_start,    // 1-cycle pulse to begin shifting out tx_byte
    input  wire [7:0] tx_byte,     // outgoing byte to clock out on sd_mosi
    output reg        busy,        // 1'b1 while an 8-bit spi byte transfer is in progress
    output reg        byte_done,   // 1-cycle pulse when 8th bit finishes and rx_byte is valid
    output reg  [7:0] rx_byte,     // received byte sampled from sd_miso

    // physical spi pins (mode 0: sclk idle low, sample miso on rising edge)
    output reg        sd_sclk,     // spi clock output
    output reg        sd_mosi,     // spi master-out slave-in
    input  wire       sd_miso      // spi master-in slave-out
);

    // spi half-period reload values: f_sclk = 100 mhz / (2 * half_period)
    localparam [15:0] INIT_HALF_PERIOD = 16'd250; // 100 mhz / (2*250) = 200 khz (<= 400 khz limit)
    localparam [15:0] FAST_HALF_PERIOD = 16'd25;   // 100 mhz / (2*4)   = 12.5 mhz

    // clock divider, bit counter, and shift registers
    reg [15:0] div_cnt;     // counts 100 mhz cycles per half-period of sd_sclk
    reg [15:0] half_period; // active half-period reload value
    reg [2:0]  bit_cnt;     // counts bits 0..7 within each 8-bit transfer
    reg [7:0]  tx_shift;    // holds remaining bits to shift out on sd_mosi
    reg [7:0]  rx_shift;    // shifts in incoming bits from sd_miso

    // synchronous spi mode 0 bit/byte state machine
    always @(posedge clk) begin
        // default 1-cycle completion strobe low each clock cycle
        byte_done <= 1'b0;

        if (!sys_rst_n) begin
            // reset divider, counters, shift registers, and spi lines to idle defaults
            div_cnt     <= 16'd0;
            half_period <= INIT_HALF_PERIOD;
            bit_cnt     <= 3'd0;
            tx_shift    <= 8'd0;
            rx_shift    <= 8'd0;
            busy        <= 1'b0;
            rx_byte     <= 8'hff;
            sd_sclk     <= 1'b0;
            sd_mosi     <= 1'b1;
        end else if (!busy) begin
            // idle state: keep sclk low, select clock rate from init_mode, and start on tx_start
            sd_sclk     <= 1'b0;
            div_cnt     <= 16'd0;
            half_period <= init_mode ? INIT_HALF_PERIOD : FAST_HALF_PERIOD;

            if (tx_start) begin
                tx_shift <= {tx_byte[6:0], 1'b0};
                rx_shift <= 8'd0;
                bit_cnt  <= 3'd0;
                busy     <= 1'b1;
                sd_mosi  <= tx_byte[7]; // present msb before first rising sclk edge
            end else begin
                sd_mosi <= 1'b1;
            end
        end else if (div_cnt == half_period - 16'd1) begin
            // half-period reached: toggle sd_sclk and advance spi mode 0 bit logic
            div_cnt <= 16'd0;

            if (!sd_sclk) begin
                // rising edge: drive sclk high and sample miso into rx_shift
                sd_sclk  <= 1'b1;
                rx_shift <= {rx_shift[6:0], sd_miso};
            end else begin
                // falling edge: pull sclk low, finish byte on bit 7, or shift next mosi bit
                sd_sclk <= 1'b0;

                if (bit_cnt == 3'd7) begin
                    rx_byte   <= rx_shift;
                    byte_done <= 1'b1;
                    busy      <= 1'b0;
                    sd_mosi   <= 1'b1;
                end else begin
                    bit_cnt  <= bit_cnt + 3'd1;
                    sd_mosi  <= tx_shift[7];
                    tx_shift <= {tx_shift[6:0], 1'b0};
                end
            end
        end else begin
            // count 100 mhz cycles until the next sclk half-period edge
            div_cnt <= div_cnt + 16'd1;
        end
    end

endmodule