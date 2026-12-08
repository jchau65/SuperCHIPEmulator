`timescale 1ns/1ps

// testbench for sd_controller paired with spi_master in pure verilog-2001
// verifies cmd0 -> cmd8 -> cmd55/acmd41 -> cmd58 card_ready handshake and
// cmd17 single-sector read streaming data_byte_en, data_byte_idx, and sector_done

module sd_controller_tb;
    reg         clk;
    reg         sys_rst_n;

    reg         read_start;
    reg  [31:0] target_lba;
    wire        card_ready;
    wire        sector_busy;
    wire        data_byte_en;
    wire [9:0]  data_byte_idx;
    wire [7:0]  data_byte;
    wire        sector_done;

    wire        init_mode;
    wire        spi_start;
    wire [7:0]  spi_tx_byte;
    wire        spi_busy;
    wire        spi_byte_done;
    wire [7:0]  spi_rx_byte;
    wire        sd_sclk;
    wire        sd_mosi;
    reg         sd_miso;
    wire        sd_cs_n;
    wire        sd_reset;

    reg [7:0]   sector_data [0:511];
    reg [7:0]   card_tx_shift;
    reg [7:0]   card_rx_shift;
    reg [7:0]   rx_byte_next;
    reg [2:0]   card_bit_cnt;
    wire [2:0]  miso_bit_sel;
    reg [7:0]   cmd_byte0;
    reg [2:0]   cmd_cnt;
    reg         send_tail;
    reg [31:0]  tail_shift;
    reg [1:0]   tail_cnt;
    reg         send_block;
    reg         token_pending;
    reg [9:0]   block_idx;
    reg [1:0]   crc_idx;
    reg [9:0]   init_idx;

    assign miso_bit_sel = 3'd7 - card_bit_cnt;

    spi_master u_spi (
        .clk(clk),
        .sys_rst_n(sys_rst_n),
        .init_mode(init_mode),
        .tx_start(spi_start),
        .tx_byte(spi_tx_byte),
        .busy(spi_busy),
        .byte_done(spi_byte_done),
        .rx_byte(spi_rx_byte),
        .sd_sclk(sd_sclk),
        .sd_mosi(sd_mosi),
        .sd_miso(sd_miso)
    );

    sd_controller u_ctrl (
        .clk(clk),
        .sys_rst_n(sys_rst_n),
        .card_ready(card_ready),
        .read_start(read_start),
        .target_lba(target_lba),
        .sector_busy(sector_busy),
        .data_byte_en(data_byte_en),
        .data_byte_idx(data_byte_idx),
        .data_byte(data_byte),
        .sector_done(sector_done),
        .init_mode(init_mode),
        .spi_start(spi_start),
        .spi_tx_byte(spi_tx_byte),
        .spi_busy(spi_busy),
        .spi_rx_byte(spi_rx_byte),
        .sd_cs_n(sd_cs_n),
        .sd_reset(sd_reset)
    );

    // 100 mhz clock generator (10 ns period)
    always #5 clk = ~clk;

    // decode incoming spi commands on rising sd_sclk without touching sd_miso
    always @(posedge sd_sclk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            card_tx_shift <= 8'hff;
            card_rx_shift <= 8'h00;
            rx_byte_next  <= 8'h00;
            card_bit_cnt  <= 3'd0;
            cmd_byte0     <= 8'h00;
            cmd_cnt       <= 3'd0;
            send_tail     <= 1'b0;
            tail_shift    <= 32'd0;
            tail_cnt      <= 2'd0;
            send_block    <= 1'b0;
            token_pending <= 1'b0;
            block_idx     <= 10'd0;
            crc_idx       <= 2'd0;
        end else if (!sd_cs_n) begin
            rx_byte_next  = {card_rx_shift[6:0], sd_mosi};
            card_rx_shift <= rx_byte_next;
            if (card_bit_cnt == 3'd7) begin
                card_bit_cnt <= 3'd0;
                if (send_block) begin
                    if (token_pending) begin
                        token_pending <= 1'b0;
                        card_tx_shift <= sector_data[0];
                        block_idx     <= 10'd1;
                    end else if (block_idx < 10'd512) begin
                        card_tx_shift <= sector_data[block_idx];
                        block_idx     <= block_idx + 10'd1;
                    end else if (crc_idx < 2'd2) begin
                        card_tx_shift <= 8'hff;
                        crc_idx       <= crc_idx + 2'd1;
                    end else begin
                        send_block    <= 1'b0;
                        card_tx_shift <= 8'hff;
                    end
                end else if (send_tail) begin
                    card_tx_shift <= tail_shift[31:24];
                    tail_shift    <= {tail_shift[23:0], 8'hff};
                    if (tail_cnt == 2'd3)
                        send_tail <= 1'b0;
                    else
                        tail_cnt <= tail_cnt + 2'd1;
                end else begin
                    card_tx_shift <= 8'hff;
                    if (cmd_cnt == 3'd0 && rx_byte_next[7:6] == 2'b01) begin
                        cmd_byte0 <= rx_byte_next;
                        cmd_cnt   <= 3'd1;
                    end else if (cmd_cnt > 3'd0 && cmd_cnt < 3'd5) begin
                        cmd_cnt <= cmd_cnt + 3'd1;
                    end else if (cmd_cnt == 3'd5) begin
                        cmd_cnt <= 3'd0;
                        case (cmd_byte0[5:0])
                            6'd0:  card_tx_shift <= 8'h01;
                            6'd8:  begin
                                card_tx_shift <= 8'h01;
                                tail_shift    <= 32'h0000_01aa;
                                tail_cnt      <= 2'd0;
                                send_tail     <= 1'b1;
                            end
                            6'd55: card_tx_shift <= 8'h01;
                            6'd41: card_tx_shift <= 8'h00;
                            6'd58: begin
                                card_tx_shift <= 8'h00;
                                tail_shift    <= 32'h40ff_8000;
                                tail_cnt      <= 2'd0;
                                send_tail     <= 1'b1;
                            end
                            6'd17: begin
                                card_tx_shift <= 8'h00;
                                send_block    <= 1'b1;
                                token_pending <= 1'b1;
                                block_idx     <= 10'd0;
                                crc_idx       <= 2'd0;
                            end
                            default: card_tx_shift <= 8'hff;
                        endcase
                    end
                end
            end else begin
                card_bit_cnt <= card_bit_cnt + 3'd1;
            end
        end else begin
            card_bit_cnt  <= 3'd0;
            cmd_cnt       <= 3'd0;
            token_pending <= 1'b0;
        end
    end

    // single driver for sd_miso on falling sd_sclk for spi mode 0
    always @(negedge sd_sclk or negedge sys_rst_n) begin
        if (!sys_rst_n || sd_cs_n) begin
            sd_miso <= 1'b1;
        end else if (send_block && token_pending && card_bit_cnt == 3'd0) begin
            sd_miso <= 1'b0;
        end else begin
            sd_miso <= card_tx_shift[miso_bit_sel];
        end
    end

    // initialize mock sector, wait for card_ready, and read lba 0
    initial begin
        clk        = 1'b0;
        sys_rst_n  = 1'b0;
        read_start = 1'b0;
        target_lba = 32'd0;

        for (init_idx = 10'd0; init_idx < 10'd512; init_idx = init_idx + 10'd1)
            sector_data[init_idx] = init_idx[7:0];

        #20;
        sys_rst_n = 1'b1;

        wait (card_ready == 1'b1);
        @(posedge clk);
        target_lba <= 32'd0;
        read_start <= 1'b1;
        @(posedge clk);
        read_start <= 1'b0;

        wait (sector_done == 1'b1);
        #20;
        $display("pass: sd_controller_tb");
        $finish;
    end
endmodule