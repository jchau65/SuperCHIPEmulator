`timescale 1ns/1ps

// testbench for sd_bootloader with color, ipf speed, and extra flags outputs
// verifies fat32 boot flow, rom bytes written to ram_64k at 0x0200,
// rom_colors/rom_ipf/rom_extra_flags outputs, and load_done assertion

module sd_bootloader_tb;
    localparam integer COLOR_W = 12;

    // clock, reset, and rom selector inputs
    reg                   clk;
    reg                   sys_rst_n;
    reg  [2:0]            game_sel;

    // boot completion, metadata config, and ram write wires
    wire                  load_done;
    wire [4*COLOR_W-1:0]  rom_colors;
    wire [15:0]           rom_ipf;
    wire [7:0]            rom_extra_flags;
    wire                  load_we;
    wire [15:0]           load_addr;
    wire [7:0]            load_data;

    // sd_controller <-> sd_bootloader wires
    wire                  card_ready;
    wire                  read_start;
    wire [31:0]           target_lba;
    wire                  sector_busy;
    wire                  data_byte_en;
    wire [9:0]            data_byte_idx;
    wire [7:0]            data_byte;
    wire                  sector_done;

    // spi_master <-> sd_controller wires
    wire                  init_mode;
    wire                  spi_start;
    wire [7:0]            spi_tx_byte;
    wire                  spi_busy;
    wire                  spi_byte_done;
    wire [7:0]            spi_rx_byte;
    wire                  sd_sclk;
    wire                  sd_mosi;
    reg                   sd_miso;
    wire                  sd_cs_n;
    wire                  sd_reset;

    // ram_64k cpu and graphics readback check wires
    reg  [15:0]           cpu_addr;
    wire [7:0]            cpu_read_data;
    reg  [15:0]           gfx_addr;
    wire [7:0]            gfx_read_data;

    // mock sd card state
    reg [7:0]             sector_buf [0:511];
    reg [7:0]             card_tx_shift;
    reg [7:0]             card_rx_shift;
    reg [2:0]             card_bit_cnt;
    reg [7:0]             cmd_frame [0:5];
    reg [2:0]             cmd_cnt;
    reg                   send_tail;
    reg [31:0]            tail_shift;
    reg [1:0]             tail_cnt;
    reg                   send_block;
    reg [9:0]             block_idx;
    reg [1:0]             crc_idx;

    // instantiate spi_master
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

    // instantiate sd_controller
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

    // instantiate sd_bootloader under test
    sd_bootloader #(
        .ROM_BASE_ADDR(16'h0200),
        .MAX_ROM_BYTES(32'd65024),
        .COLOR_W(COLOR_W),
        .DEFAULT_IPF(16'd20),
        .DEFAULT_FLAGS(8'h00)
    ) u_bl (
        .clk(clk),
        .sys_rst_n(sys_rst_n),
        .game_sel(game_sel),
        .load_done(load_done),
        .rom_colors(rom_colors),
        .rom_ipf(rom_ipf),
        .rom_extra_flags(rom_extra_flags),
        .load_we(load_we),
        .load_addr(load_addr),
        .load_data(load_data),
        .card_ready(card_ready),
        .read_start(read_start),
        .target_lba(target_lba),
        .sector_busy(sector_busy),
        .data_byte_en(data_byte_en),
        .data_byte_idx(data_byte_idx),
        .data_byte(data_byte),
        .sector_done(sector_done)
    );

    // instantiate ram_64k
    ram_64k u_ram (
        .clk(clk),
        .sys_rst_n(sys_rst_n),
        .load_done(load_done),
        .load_we(load_we),
        .load_addr(load_addr),
        .load_data(load_data),
        .cpu_addr(cpu_addr),
        .cpu_write_data(8'h00),
        .cpu_write_en(1'b0),
        .cpu_read_data(cpu_read_data),
        .gfx_addr(gfx_addr),
        .gfx_read_data(gfx_read_data)
    );

    // 100 mhz clock generator (10 ns period)
    always #5 clk = ~clk;

    // populate synthetic fat32 vbr, root directory, or rom sector
    task fill_sector;
        input integer kind; // 0=vbr, 1=root dir, 2=rom bytes
        integer k;
        begin
            for (k = 0; k < 512; k = k + 1)
                sector_buf[k] = 8'h00;

            if (kind == 0) begin
                // 1 sec/cluster, 1 reserved sec, 1 fat, 1 fat sector, root cluster = 2
                sector_buf[16'h0d] = 8'h01;
                sector_buf[16'h0e] = 8'h01;
                sector_buf[16'h10] = 8'h01;
                sector_buf[16'h24] = 8'h01;
                sector_buf[16'h2c] = 8'h02;
            end else if (kind == 1) begin
                // entry 0: "DEMO    CH8", attr=0x20, start_clus=3, size=4 bytes
                sector_buf[0]  = "D"; sector_buf[1]  = "E"; sector_buf[2]  = "M"; sector_buf[3]  = "O";
                sector_buf[4]  = " "; sector_buf[5]  = " "; sector_buf[6]  = " "; sector_buf[7]  = " ";
                sector_buf[8]  = "C"; sector_buf[9]  = "H"; sector_buf[10] = "8";
                sector_buf[11] = 8'h20;
                sector_buf[26] = 8'h03;
                sector_buf[28] = 8'h04;
            end else if (kind == 2) begin
                // 4-byte sample program: 00 e0 a2 00
                sector_buf[0] = 8'h00;
                sector_buf[1] = 8'he0;
                sector_buf[2] = 8'ha2;
                sector_buf[3] = 8'h00;
            end
        end
    endtask

    // sample mosi on rising sd_sclk and serve mock sd responses
    always @(posedge sd_sclk) begin
        if (!sd_cs_n) begin
            card_rx_shift <= {card_rx_shift[6:0], sd_mosi};
            if (card_bit_cnt == 3'd7) begin
                card_bit_cnt <= 3'd0;
                if (send_block) begin
                    if (block_idx < 10'd512) begin
                        card_tx_shift <= sector_buf[block_idx];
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
                    if (cmd_cnt == 3'd0 && {card_rx_shift[6:0], sd_mosi}[7:6] == 2'b01) begin
                        cmd_frame[0] <= {card_rx_shift[6:0], sd_mosi};
                        cmd_cnt      <= 3'd1;
                    end else if (cmd_cnt > 3'd0 && cmd_cnt < 3'd5) begin
                        cmd_frame[cmd_cnt] <= {card_rx_shift[6:0], sd_mosi};
                        cmd_cnt            <= cmd_cnt + 3'd1;
                    end else if (cmd_cnt == 3'd5) begin
                        cmd_cnt <= 3'd0;
                        case (cmd_frame[0][5:0])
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
                                if ({cmd_frame[1], cmd_frame[2], cmd_frame[3], cmd_frame[4]} == 32'd2)
                                    fill_sector(1);
                                else if ({cmd_frame[1], cmd_frame[2], cmd_frame[3], cmd_frame[4]} >= 32'd3)
                                    fill_sector(2);
                                else
                                    fill_sector(0);
                                card_tx_shift <= 8'h00;
                                send_block    <= 1'b1;
                                block_idx     <= 10'd0;
                                crc_idx       <= 2'd0;
                                sd_miso       <= 1'b0;
                            end
                            default: card_tx_shift <= 8'hff;
                        endcase
                    end
                end
            end else begin
                card_bit_cnt <= card_bit_cnt + 3'd1;
            end
        end else begin
            card_bit_cnt <= 3'd0;
            sd_miso      <= 1'b1;
        end
    end

    // drive miso on falling sd_sclk for spi mode 0
    always @(negedge sd_sclk) begin
        if (sd_cs_n) begin
            sd_miso <= 1'b1;
        end else if (send_block && block_idx == 10'd0 && card_bit_cnt == 3'd0) begin
            sd_miso <= 1'b0;
        end else begin
            sd_miso <= card_tx_shift[7 - card_bit_cnt];
        end
    end

    // run bootloader until load_done and verify ram data plus metadata outputs
    initial begin
        clk           = 1'b0;
        sys_rst_n     = 1'b0;
        game_sel      = 3'd0;
        cpu_addr      = 16'h0200;
        gfx_addr      = 16'h0201;
        sd_miso       = 1'b1;
        card_tx_shift = 8'hff;
        card_rx_shift = 8'h00;
        card_bit_cnt  = 3'd0;
        cmd_cnt       = 3'd0;
        send_tail     = 1'b0;
        tail_shift    = 32'd0;
        tail_cnt      = 2'd0;
        send_block    = 1'b0;
        block_idx     = 10'd0;
        crc_idx       = 2'd0;
        fill_sector(0);

        #20;
        sys_rst_n = 1'b1;

        wait (load_done == 1'b1);
        @(posedge clk);
        cpu_addr <= 16'h0200;
        gfx_addr <= 16'h0201;
        @(posedge clk);
        #1;
        if (cpu_read_data !== 8'h00 || gfx_read_data !== 8'he0) begin
            $display("fail: rom byte mismatch in ram_64k (cpu=%h, gfx=%h)", cpu_read_data, gfx_read_data);
            $fatal(1);
        end
        if (rom_ipf !== 16'd20 || rom_extra_flags !== 8'h00 || rom_colors !== 48'hfff_ccc_666_000) begin
            $display("fail: rom config mismatch (ipf=%0d, flags=%h, colors=%h)", rom_ipf, rom_extra_flags, rom_colors);
            $fatal(1);
        end

        $display("pass: sd_bootloader_tb");
        $finish;
    end
endmodule