module sd_loader(
    input wire clk, //100Mhz clock on board
    input wire sys_rst_n, //active low synchronised reset button
    input wire [2:0] game sel, //board switches select game 0-7
    output reg load_done, //turns to 1 when game is copied to ram
    //ram loader write interface
    output reg load_we,
    output reg [15:0] load_addr,
    output reg [7:0] load_data,
    //nexys a7 100t microsd pins, spi protocol
    output reg sd_sclk, //spi clock out
    output reg sd_mosi, //spi master-out slave-in (cmd and data sent to sd card on setup edge)
    input wire sd_miso, //spi master-in slave-out (responses and data from sd card)
    output reg sd_cs_n, //active low chip select
    output wire sd_reset //sd card reset/power  
)
//clock divider registers
reg [15:0] div_cnt; //counts clock cycles per half period of sd_sclk
reg [15:0] half_period; //reload value
reg init_mode; //1 during sd card init, 0 after init
//shift & bit tracking registers
reg [2:0] bit_cnt //counts bits in byte transfer
reg [7:0] tx_shift //holds outgoing bits shifted out to mosi
reg [7:0] rx_shift //holds incoming bits from miso on each sd_sclk edge
//handshake & output registers
reg spi_start; //pulse from sd fsm to start sending spi_tx_byte
reg [7:0] spi_tx_byte; //byte clock out on sd_mosi
output reg spi_busy; //1 when transfer active, 0 idle
output reg spi_byte_done; //1 cycle pulse when 8th bit finishes and spy_rx_byte valid
output reg [7:0] spi_rx_byte; //received 8-bit byte from sd_miso
//clock half periods
localparam [15:0] INIT_HALF_PERIOD = 16'd250; // 100MHz/(2*250) = 200kHz (<=400kHz)
localparam [15:0] FAST_HALF_PERIOD = 16'd4; // 100Mhz/(2*4) = 12.5MHz

always @(posedge clk) begin
    spi_byte_done <= 1'b0; //sets pulse to zero
    if (!sys_rst_n) begin
        div_cnt <= 16'd0; //sets clock count to zero
        half_period <= INIT_HALF_PERIOD; //sets half period to initial half period
        bit_cnt <= 3'd0; //sets bit count in transfer to 0
        tx_shift <= 8'd0; //sets outgoing btis to 0
        rx_shift <= 8'd0; //sets incoming bits to 0
        spi_start <= 1'b0; //sets pulse from sd fsm to 0
        spi_rx_byte <= 8'd0; //sets byte clock out on mosi to 0
        sd_sclk <= 1'b0; //sets spi clock out to 0
        sd_mosi <= 1'b0; //sets data sent on setup edge to 0
    end else begin //when spi_reset_n is high
        if (!spi_busy) begin //if spi transfer is idle
            sd_sclk <= 1'b0; //resets spi clock to 0
            div_cnt <= 16'b0; //sets clock count to 0
            half_period <= init_mode ? INIT_HALF_PERIOD : FAST_HALF_PERIOD; //if init_mode is 1 then init_mode = init_half_period else init_mode = fast_half_period
            if (spi_start) begin //if data send signal is received
                tx_shift <= {spi_tx_byte[6:0], 1'b0}; //drops most sig. bit, shifts to left and adds new least sig.bit w/ 0
                rx_shift <= 8'd0; //sets incoming bits to 0
                bit_cnt <= 3'd0; //sets bit count to 0
                spi_busy <= 1'b1; //sets spi_busy to transfer active
                sd_mosi <= spi_tx_byte[7]; //sets up msb before first rising edge
            end else begin
                sd_mosi <= 1'b1; //master-out slave-in on
            end
        end else begin
            if (div_cnt == half_period - 16'd1) begin
                div_cnt <= 16'd0;

                if (!sd_sclk) begin
                    //sample miso at rising edge (clock idle low, SPI mode 0)
                    sd_sclk <= 1'b1; //sd clock out on
                    rx_shift <= {rx_shift[6:0], sd_miso}; //similar as before, drops most sig bit, shift left by 1 and replace right bit with sd_miso
                end else begin
                    //finish bit / setup next mosi bit at falling edge
                    sd_sclk <= 1'b0; //sd clock out off
                    if (bit_cnt == 3'd7) begin // if bit count in byte transfer full
                        spi_rx_byte <= rx_shift; //changes incoming miso bits to shifted bits
                        spi_byte_done <= 1'b1; //sends high puls, signals 8th bit transferred and valid
                        spi_busy <= 1'b0; //changes spi status to idle
                        spi_mosi <= 1'b1; //changes master-out slave-in back to on
                    end else begin
                        bit_cnt <= bit_cnt +3'd1; //add 1 to bit count
                        sd_mosi <= tx_shift[7]; //changes spi_mosi to shifted tx
                        tx_shift <= {tx_shift[6:0], 1'b0}; //drops most sig. bit to left and adds new least sig.bit w/0
                    end
                end
            end else begin
                div_cnt <= div_cnt + 16'd1; //advances div count by 1
            end
        end
    end
end



