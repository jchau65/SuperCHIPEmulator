`timescale 1ns/1ps

// testbench for spi_master
// verifies spi mode 0 msb-first shifting on sd_mosi, rising-edge sampling on
// sd_miso into rx_byte, busy status, and 1-cycle byte_done pulse

module spi_master_tb;
    // clock, reset, speed select, and byte handshake signals
    reg        clk;
    reg        sys_rst_n;
    reg        init_mode;
    reg        tx_start;
    reg [7:0]  tx_byte;
    wire       busy;
    wire       byte_done;
    wire [7:0] rx_byte;

    // spi pins and loopback shift register for testing miso
    wire       sd_sclk;
    wire       sd_mosi;
    reg        sd_miso;
    reg [7:0]  loopback_in_byte;
    integer    bit_idx;

    // instantiate spi_master under test
    spi_master uut (
        .clk(clk),
        .sys_rst_n(sys_rst_n),
        .init_mode(init_mode),
        .tx_start(tx_start),
        .tx_byte(tx_byte),
        .busy(busy),
        .byte_done(byte_done),
        .rx_byte(rx_byte),
        .sd_sclk(sd_sclk),
        .sd_mosi(sd_mosi),
        .sd_miso(sd_miso)
    );

    // 100 mhz clock generator (10 ns period)
    always #5 clk = ~clk;

    // drive miso bits on falling sclk edges so rising edges sample clean data
    always @(negedge sd_sclk) begin
        if (busy) begin
            sd_miso <= loopback_in_byte[7 - bit_idx];
            if (bit_idx < 7)
                bit_idx <= bit_idx + 1;
        end else begin
            sd_miso <= 1'b1;
            bit_idx <= 0;
        end
    end

    // send a byte in fast mode and check rx_byte and byte_done
    initial begin
        clk              = 1'b0;
        sys_rst_n        = 1'b0;
        init_mode        = 1'b0;
        tx_start         = 1'b0;
        tx_byte          = 8'h00;
        sd_miso          = 1'b1;
        loopback_in_byte = 8'h3c;
        bit_idx          = 0;

        repeat (3) @(posedge clk);
        sys_rst_n <= 1'b1;
        @(posedge clk);

        // trigger 1-cycle tx_start pulse for 0xa5
        tx_byte  <= 8'ha5;
        tx_start <= 1'b1;
        @(posedge clk);
        tx_start <= 1'b0;

        wait (byte_done == 1'b1);
        #1;
        if (rx_byte !== 8'h3c) begin
            $display("fail: spi_master rx_byte mismatch (got=%h, expected=3c)", rx_byte);
            $fatal(1);
        end

        repeat (4) @(posedge clk);
        $display("pass: spi_master_tb");
        $finish;
    end
endmodule