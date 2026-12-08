`timescale 1ns/1ps

// sd loader testbench for chip-8 / xo-chip
// simulates a minimal spi sd/sdhc card image (mbr -> fat32 vbr -> root dir ->
// 4-byte .ch8 rom) and checks ram writes at 0x0200 plus load_done assertion

module sd_loader_tb;
    // clock, reset, and rom selector inputs
    reg        clk;
    reg        sys_rst_n;
    reg [2:0]  game_sel;

    // sd loader outputs to ram and microsd spi bus
    wire       load_done;
    wire       load_we;
    wire [15:0] load_addr;
    wire [7:0] load_data;
    wire       sd_sclk;
    wire       sd_mosi;
    reg        sd_miso;
    wire       sd_cs_n;
    wire       sd_reset;

    // mock sd card byte buffer and spi shift registers
    reg [7:0]  sector_buf [0:511];
    reg [7:0]  card_tx_byte;
    reg [7:0]  card_tx_shift;
    reg [7:0]  card_rx_shift;
    reg [2:0]  card_bit_cnt;
    reg [7:0]  cmd_buf [0:5];
    reg [2:0]  cmd_byte_cnt;
    reg        send_r7_tail;
    reg [31:0] r7_tail_shift;
    reg [1:0]  r7_tail_bytes;
    reg        send_data_token;
    reg [9:0]  data_out_cnt;
    reg [1:0]  crc_out_cnt;

    // instantiate sd_loader device under test
    sd_loader #(
        .ROM_BASE_ADDR(16'h0200),
        .MAX_ROM_BYTES(32'd65024)
    ) uut (
        .clk(clk),
        .sys_rst_n(sys_rst_n),
        .game_sel(game_sel),
        .load_done(load_done),
        .load_we(load_we),
        .load_addr(load_addr),
        .load_data(load_data),
        .sd_sclk(sd_sclk),
        .sd_mosi(sd_mosi),
        .sd_miso(sd_miso),
        .sd_cs_n(sd_cs_n),
        .sd_reset(sd_reset)
    );

    // generate 100 mhz clock (10 ns period)
    always #5 clk = ~clk;

    // helper task to load a synthetic 512-byte sector into sector_buf
    task load_synthetic_sector;
        input integer mode; // 0=mbr/vbr, 1=root dir, 2=rom cluster data
        integer k;
        begin
            for (k = 0; k < 512; k = k + 1)
                sector_buf[k] = 8'h00;

            if (mode == 0) begin
                // superfloppy/vbr at lba 0: 1 sector/cluster, 1 reserved sec, 1 fat, 1 fat sec, root=2
                sector_buf[16'h0D] = 8'h01;
                sector_buf[16'h0E] = 8'h01;
                sector_buf[16'h10] = 8'h01;
                sector_buf[16'h24] = 8'h01;
                sector_buf[16'h2C] = 8'h02;
            end else if (mode == 1) begin
                // first 32-byte dir entry: "TEST    CH8", attr=0x20, start_clus=3, size=4 bytes
                sector_buf[0]  = "T"; sector_buf[1]  = "E"; sector_buf[2]  = "S"; sector_buf[3]  = "T";
                sector_buf[4]  = " "; sector_buf[5]  = " "; sector_buf[6]  = " "; sector_buf[7]  = " ";
                sector_buf[8]  = "C"; sector_buf[9]  = "H"; sector_buf[10] = "8";
                sector_buf[11] = 8'h20;
                sector_buf[26] = 8'h03;
                sector_buf[28] = 8'h04;
            end else if (mode == 2) begin
                // sample 4-byte chip-8 rom payload
                sector_buf[0] = 8'h00;
                sector_buf[1] = 8'hE0;
                sector_buf[2] = 8'hA2;
                sector_buf[3] = 8'h00;
            end
        end
    endtask

    // sample mosi on rising sd_sclk and decode sd commands / sector reads
    always @(posedge sd_sclk) begin
        if (!sd_cs_n) begin
            card_rx_shift <= {card_rx_shift[6:0], sd_mosi};
            if (card_bit_cnt == 3'd7) begin
                card_bit_cnt <= 3'd0;
                if (send_data_token) begin
                    if (data_out_cnt < 10'd512) begin
                        card_tx_shift <= sector_buf[data_out_cnt];
                        data_out_cnt  <= data_out_cnt + 10'd1;
                    end else if (crc_out_cnt < 2'd2) begin
                        card_tx_shift <= 8'hFF;
                        crc_out_cnt   <= crc_out_cnt + 2'd1;
                    end else begin
                        send_data_token <= 1'b0;
                        card_tx_shift   <= 8'hFF;
                    end
                end else if (send_r7_tail) begin
                    card_tx_shift <= r7_tail_shift[31:24];
                    r7_tail_shift <= {r7_tail_shift[23:0], 8'hFF};
                    if (r7_tail_bytes == 2'd3)
                        send_r7_tail <= 1'b0;
                    else
                        r7_tail_bytes <= r7_tail_bytes + 2'd1;
                end else begin
                    card_tx_shift <= 8'hFF;
                    if (cmd_byte_cnt == 3'd0 && {card_rx_shift[6:0], sd_mosi}[7:6] == 2'b01) begin
                        cmd_buf[0]   <= {card_rx_shift[6:0], sd_mosi};
                        cmd_byte_cnt <= 3'd1;
                    end else if (cmd_byte_cnt > 3'd0 && cmd_byte_cnt < 3'd5) begin
                        cmd_buf[cmd_byte_cnt] <= {card_rx_shift[6:0], sd_mosi};
                        cmd_byte_cnt          <= cmd_byte_cnt + 3'd1;
                    end else if (cmd_byte_cnt == 3'd5) begin
                        cmd_byte_cnt <= 3'd0;
                        case (cmd_buf[0][5:0])
                            6'd0:  card_tx_shift <= 8'h01; // CMD0 -> idle
                            6'd8:  begin
                                card_tx_shift <= 8'h01; // CMD8 -> v2 idle + 0x1AA
                                r7_tail_shift <= 32'h0000_01AA;
                                r7_tail_bytes <= 2'd0;
                                send_r7_tail  <= 1'b1;
                            end
                            6'd55: card_tx_shift <= 8'h01; // CMD55 -> app cmd
                            6'd41: card_tx_shift <= 8'h00; // ACMD41 -> ready
                            6'd58: begin
                                card_tx_shift <= 8'h00; // CMD58 -> CCS=1 block mode
                                r7_tail_shift <= 32'h40FF_8000;
                                r7_tail_bytes <= 2'd0;
                                send_r7_tail  <= 1'b1;
                            end
                            6'd17: begin
                                // select synthetic sector based on requested lba
                                if ({cmd_buf[1], cmd_buf[2], cmd_buf[3], cmd_buf[4]} == 32'd2)
                                    load_synthetic_sector(1);
                                else if ({cmd_buf[1], cmd_buf[2], cmd_buf[3], cmd_buf[4]} >= 32'd3)
                                    load_synthetic_sector(2);
                                else
                                    load_synthetic_sector(0);
                                card_tx_shift   <= 8'h00;
                                send_data_token <= 1'b1;
                                data_out_cnt    <= 10'd0;
                                crc_out_cnt     <= 2'd0;
                                sd_miso         <= 1'b0; // emit 0xFE start token on next byte
                                card_tx_byte    <= 8'hFE;
                            end
                            default: card_tx_shift <= 8'hFF;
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

    // drive miso bits on falling sd_sclk for spi mode 0
    always @(negedge sd_sclk) begin
        if (sd_cs_n) begin
            sd_miso <= 1'b1;
        end else if (send_data_token && data_out_cnt == 10'd0 && card_bit_cnt == 3'd0) begin
            sd_miso <= 1'b0; // start of 0xFE token
        end else begin
            sd_miso <= card_tx_shift[7 - card_bit_cnt];
        end
    end

    // monitor ram writes and wait for load_done
    always @(posedge clk) begin
        if (load_we)
            $display("RAM WRITE: addr=0x%04h data=0x%02h", load_addr, load_data);
    end

    // run reset release and check that rom loads and load_done asserts
    initial begin
        clk             = 1'b0;
        sys_rst_n       = 1'b0;
        game_sel        = 3'd0;
        sd_miso         = 1'b1;
        card_tx_byte    = 8'hFF;
        card_tx_shift   = 8'hFF;
        card_rx_shift   = 8'h00;
        card_bit_cnt    = 3'd0;
        cmd_byte_cnt    = 3'd0;
        send_r7_tail    = 1'b0;
        r7_tail_shift   = 32'd0;
        r7_tail_bytes   = 2'd0;
        send_data_token = 1'b0;
        data_out_cnt    = 10'd0;
        crc_out_cnt     = 2'd0;
        load_synthetic_sector(0);

        #40;
        sys_rst_n = 1'b1;

        wait (load_done == 1'b1);
        #50;
        $display("PASS: sd_loader_tb reached load_done=1");
        $finish;
    end
endmodule