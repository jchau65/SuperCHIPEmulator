`timescale 1ns/1ps

// testbench for sd_bootloader in pure verilog-2001
// verifies fat32 boot flow, rom bytes written to ram_64k at 0x0200,
// rom_colors/rom_ipf/rom_extra_flags outputs, and load_done assertion

module sd_bootloader_tb;
    parameter COLOR_W = 12;

    reg                  clk;
    reg                  sys_rst_n;
    reg  [2:0]           game_sel;

    wire                 load_done;
    wire [4*COLOR_W-1:0] rom_colors;
    wire [15:0]          rom_ipf;
    wire [7:0]           rom_extra_flags;
    wire                 load_we;
    wire [15:0]          load_addr;
    wire [7:0]           load_data;

    wire                 card_ready;
    wire                 read_start;
    wire [31:0]          target_lba;
    wire                 sector_busy;
    wire                 data_byte_en;
    wire [9:0]           data_byte_idx;
    wire [7:0]           data_byte;
    wire                 sector_done;

    wire                 init_mode;
    wire                 spi_start;
    wire [7:0]           spi_tx_byte;
    wire                 spi_busy;
    wire                 spi_byte_done;
    wire [7:0]           spi_rx_byte;
    wire                 sd_sclk;
    wire                 sd_mosi;
    reg                  sd_miso;
    wire                 sd_cs_n;
    wire                 sd_reset;

    reg  [15:0]          cpu_addr;
    wire [7:0]           cpu_read_data;
    reg  [15:0]          gfx_addr;
    wire [7:0]           gfx_read_data;

    reg [7:0]            sector_buf [0:511];
    reg [7:0]            card_tx_shift;
    reg [7:0]            card_rx_shift;
    reg [2:0]            card_bit_cnt;
    reg [7:0]            cmd_byte0;
    reg [7:0]            cmd_arg1;
    reg [7:0]            cmd_arg2;
    reg [7:0]            cmd_arg3;
    reg [7:0]            cmd_arg4;
    reg [2:0]            cmd_cnt;
    reg                  send_tail;
    reg [31:0]           tail_shift;
    reg [1:0]            tail_cnt;
    reg                  send_block;
    reg                  token_pending;
    reg [9:0]            block_idx;
    reg [1:0]            crc_idx;
    reg [1:0]            sector_kind;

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

    // select sector bytes according to requested lba
    always @(*) begin
        if (sector_kind == 2'd1) begin
            // root dir sector: "DEMO    CH8", attr=0x20, start_clus=3, size=4 bytes
            case (block_idx)
                10'd0:  card_tx_shift = "D";
                10'd1:  card_tx_shift = "E";
                10'd2:  card_tx_shift = "M";
                10'd3:  card_tx_shift = "O";
                10'd4:  card_tx_shift = " ";
                10'd5:  card_tx_shift = " ";
                10'd6:  card_tx_shift = " ";
                10'd7:  card_tx_shift = " ";
                10'd8:  card_tx_shift = "C";
                10'd9:  card_tx_shift = "H";
                10'd10: card_tx_shift = "8";
                10'd11: card_tx_shift = 8'h20;
                10'd26: card_tx_shift = 8'h03;
                10'd28: card_tx_shift = 8'h04;
                default: card_tx_shift = 8'h00;
            endcase
        end else if (sector_kind == 2'd2) begin
            // 4-byte sample chip-8 rom payload: 00 e0 a2 00
            case (block_idx)
                10'd0:   card_tx_shift = 8'h00;
                10'd1:   card_tx_shift = 8'he0;
                10'd2:   card_tx_shift = 8'ha2;
                10'd3:   card_tx_shift = 8'h00;
                default: card_tx_shift = 8'h00;
            endcase
        end else begin
            // vbr sector: 1 sec/clus, 1 rsvd sec, 1 fat, 1 fat sec, root_clus=2
            case (block_idx)
                10'h00d: card_tx_shift = 8'h01;
                10'h00e: card_tx_shift = 8'h01;
                10'h010: card_tx_shift = 8'h01;
                10'h024: card_tx_shift = 8'h01;
                10'h02c: card_tx_shift = 8'h02;
                default: card_tx_shift = 8'h00;
            endcase
        end
    end

    // decode spi commands and step sector/response byte counters on rising sd_sclk
    always @(posedge sd_sclk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            card_rx_shift <= 8'h00;
            card_bit_cnt  <= 3'd0;
            cmd_byte0     <= 8'h00;
            cmd_arg1      <= 8'h00;
            cmd_arg2      <= 8'h00;
            cmd_arg3      <= 8'h00;
            cmd_arg4      <= 8'h00;
            cmd_cnt       <= 3'd0;
            send_tail     <= 1'b0;
            tail_shift    <= 32'd0;
            tail_cnt      <= 2'd0;
            send_block    <= 1'b0;
            token_pending <= 1'b0;
            block_idx     <= 10'd0;
            crc_idx       <= 2'd0;
            sector_kind   <= 2'd0;
        end else if (!sd_cs_n) begin
            card_rx_shift <= {card_rx_shift[6:0], sd_mosi};
            if (card_bit_cnt == 3'd7) begin
                card_bit_cnt <= 3'd0;
                if (send_block) begin
                    if (token_pending) begin
                        token_pending <= 1'b0;
                        block_idx     <= 10'd1;
                    end else if (block_idx < 10'd512) begin
                        block_idx <= block_idx + 10'd1;
                    end else if (crc_idx < 2'd2) begin
                        crc_idx <= crc_idx + 2'd1;
                    end else begin
                        send_block <= 1'b0;
                    end
                end else if (send_tail) begin
                    tail_shift <= {tail_shift[23:0], 8'hff};
                    if (tail_cnt == 2'd3)
                        send_tail <= 1'b0;
                    else
                        tail_cnt <= tail_cnt + 2'd1;
                end else begin
                    if (cmd_cnt == 3'd0 && {card_rx_shift[6:0], sd_mosi}[7:6] == 2'b01) begin
                        cmd_byte0 <= {card_rx_shift[6:0], sd_mosi};
                        cmd_cnt   <= 3'd1;
                    end else if (cmd_cnt == 3'd1) begin
                        cmd_arg1 <= {card_rx_shift[6:0], sd_mosi};
                        cmd_cnt  <= 3'd2;
                    end else if (cmd_cnt == 3'd2) begin
                        cmd_arg2 <= {card_rx_shift[6:0], sd_mosi};
                        cmd_cnt  <= 3'd3;
                    end else if (cmd_cnt == 3'd3) begin
                        cmd_arg3 <= {card_rx_shift[6:0], sd_mosi};
                        cmd_cnt  <= 3'd4;
                    end else if (cmd_cnt == 3'd4) begin
                        cmd_arg4 <= {card_rx_shift[6:0], sd_mosi};
                        cmd_cnt  <= 3'd5;
                    end else if (cmd_cnt == 3'd5) begin
                        cmd_cnt <= 3'd0;
                        case (cmd_byte0[5:0])
                            6'd8: begin
                                tail_shift <= 32'h0000_01aa;
                                tail_cnt   <= 2'd0;
                                send_tail  <= 1'b1;
                            end
                            6'd58: begin
                                tail_shift <= 32'h40ff_8000;
                                tail_cnt   <= 2'd0;
                                send_tail  <= 1'b1;
                            end
                            6'd17: begin
                                if ({cmd_arg1, cmd_arg2, cmd_arg3, {card_rx_shift[6:0], sd_mosi}} == 32'd2)
                                    sector_kind <= 2'd1;
                                else if ({cmd_arg1, cmd_arg2, cmd_arg3, {card_rx_shift[6:0], sd_mosi}} >= 32'd3)
                                    sector_kind <= 2'd2;
                                else
                                    sector_kind <= 2'd0;
                                send_block    <= 1'b1;
                                token_pending <= 1'b1;
                                block_idx     <= 10'd0;
                                crc_idx       <= 2'd0;
                            end
                            default: ;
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
        end else if (send_block && !token_pending && block_idx <= 10'd512) begin
            sd_miso <= card_tx_shift[3'd7 - card_bit_cnt];
        end else if (send_tail) begin
            sd_miso <= tail_shift[31 - {card_bit_cnt}];
        end else if (cmd_cnt == 3'd0 && card_bit_cnt == 3'd0) begin
            case (cmd_byte0[5:0])
                6'd0,
                6'd8,
                6'd55: sd_miso <= 1'b0; // r1 = 0x01 (lsb bit 0 is 1, bit 7 is 0)
                6'd41,
                6'd58,
                6'd17: sd_miso <= 1'b0; // r1 = 0x00
                default: sd_miso <= 1'b1;
            endcase
        end else begin
            sd_miso <= 1'b1;
        end
    end

    // run bootloader until load_done and verify ram data plus metadata outputs
    initial begin
        clk       = 1'b0;
        sys_rst_n = 1'b0;
        game_sel  = 3'd0;
        cpu_addr  = 16'h0200;
        gfx_addr  = 16'h0201;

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
            $stop;
        end
        if (rom_ipf !== 16'd20 || rom_extra_flags !== 8'h00 || rom_colors !== 48'hfff_ccc_666_000) begin
            $display("fail: rom config mismatch (ipf=%0d, flags=%h, colors=%h)", rom_ipf, rom_extra_flags, rom_colors);
            $stop;
        end

        $display("pass: sd_bootloader_tb");
        $finish;
    end
endmodule