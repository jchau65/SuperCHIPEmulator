// fat32 rom bootloader for chip-8 / xo-chip
// parses mbr/vbr, scans fat32 root directory for the game_sel-th .ch8/.xo8 rom,
// follows fat32 cluster chains, streams bytes into ram_64k starting at 16'h0200,
// outputs 4x rom colors, configurable ipf speed, and extra flags, and asserts load_done
// ai usage statement - ai was used for this piece of code. it was tested and verified
// against a working emulator and manually looked through to confirm no errors

module sd_bootloader #(
    parameter [15:0]  ROM_BASE_ADDR    = 16'h0200, // standard chip-8 / xo-chip program entry address
    parameter [31:0]  MAX_ROM_BYTES    = 32'd65024, // caps at 65536 - 512 to prevent 16-bit wrap
    parameter integer COLOR_W          = 12,       // bit width per color entry (e.g. 12 for rgb444, 16 for rgb565)
    parameter [15:0]  DEFAULT_IPF      = 16'd20,   // default instructions per frame (standard = 20 ipf)
    parameter [7:0]   DEFAULT_FLAGS    = 8'h00,    // default reserved flags byte
    parameter [4*12-1:0] DEFAULT_COLORS_12 = {12'hfff, 12'hccc, 12'h666, 12'h000} // 4 default 12-bit colors
)(
    // clock, reset, game selector, and completion handshake
    input  wire                   clk,             // 100 mhz system clock
    input  wire                   sys_rst_n,       // active-low synchronous reset
    input  wire [2:0]             game_sel,        // selected rom index (0..7)
    output reg                    load_done,       // asserted high once rom transfer to ram completes

    // per-rom configuration outputs (ipf supports 20, 500-1000, or custom 16-bit counts)
    output reg  [4*COLOR_W-1:0]   rom_colors,      // 4 packed color entries for gpu planes/palette
    output reg  [15:0]            rom_ipf,         // instructions per frame target for cpu tick gating
    output reg  [7:0]             rom_extra_flags, // reserved flags byte for future features

    // ram_64k loader write port
    output reg                    load_we,         // 1-cycle active-high write enable per rom byte
    output reg  [15:0]            load_addr,       // destination byte address in ram_64k
    output reg  [7:0]             load_data,       // rom byte written to ram_64k

    // sd_controller sector read interface
    input  wire                   card_ready,      // goes high once sd_controller finishes initialization
    output reg                    read_start,      // 1-cycle pulse requesting a 512-byte sector read
    output reg  [31:0]            target_lba,      // requested 512-byte sector lba
    input  wire                   sector_busy,     // high while sd_controller is reading a sector
    input  wire                   data_byte_en,    // 1-cycle pulse for each valid sector byte
    input  wire [9:0]             data_byte_idx,   // byte offset (0..511) inside current sector
    input  wire [7:0]             data_byte,       // sector byte from sd_controller
    input  wire                   sector_done      // 1-cycle pulse when current 512-byte sector finishes
);

    // bootloader top-level states
    localparam [1:0]
        BL_IDLE      = 2'd0, // wait for reset release and card_ready
        BL_REQ_SEC   = 2'd1, // pulse read_start for target_lba
        BL_WAIT_SEC  = 2'd2, // collect data_byte_en bytes until sector_done pulses
        BL_DONE      = 2'd3; // rom loaded; hold load_done high

    // fat32 parsing phases
    localparam [2:0]
        FAT_PHASE_MBR_OR_VBR = 3'd0, // check lba 0 partition table (0x1c6..0x1c9) or direct vbr
        FAT_PHASE_VBR        = 3'd1, // parse fat32 bpb layout fields from vbr
        FAT_PHASE_ROOT_DIR   = 3'd2, // scan 32-byte root directory entries for .ch8/.xo8
        FAT_PHASE_FILE_DATA  = 3'd3, // stream rom file bytes into ram_64k
        FAT_PHASE_FAT_LOOKUP = 3'd4; // read 32-bit next-cluster entry from fat table

    // state, reset edge, and fat32 volume layout registers
    reg [1:0]  bl_state;               // current bootloader state
    reg        sys_rst_n_prev;         // previous sys_rst_n sample for 0 -> 1 edge detect
    reg [2:0]  latched_game_sel;       // latched game_sel value (0..7)
    reg [2:0]  fat_phase;              // active fat32 phase
    reg [31:0] partition_lba;          // start lba of partition 1 (0 if direct vbr)
    reg [7:0]  sec_per_clus;           // sectors per cluster (vbr offset 0x0d)
    reg [15:0] rsvd_sec_cnt;           // reserved sectors before fat (vbr offset 0x0e..0x0f)
    reg [7:0]  num_fats;               // number of fat copies (vbr offset 0x10)
    reg [31:0] fat_sz_32;              // sectors per fat32 table (vbr offset 0x24..0x27)
    reg [31:0] root_clus;              // root directory first cluster (vbr offset 0x2c..0x2f)
    reg [31:0] fat_begin_lba;          // first lba of fat table
    reg [31:0] cluster_begin_lba;      // first lba of cluster 2 data region

    // directory entry, cluster chain, and rom streaming registers
    reg [31:0] curr_clus;              // active cluster number
    reg [7:0]  clus_sec_idx;           // sector index (0 .. sec_per_clus - 1) within curr_clus
    reg [4:0]  dir_entry_byte;         // byte counter (0..31) within current 32-byte dir entry
    reg [7:0]  dir_byte0;              // first byte of 8.3 filename
    reg [7:0]  dir_ext0;               // extension character 0
    reg [7:0]  dir_ext1;               // extension character 1
    reg [7:0]  dir_ext2;               // extension character 2
    reg [7:0]  dir_attr;               // directory entry attribute byte (offset 11)
    reg [15:0] dir_clus_hi;            // high 16 bits of file start cluster (offsets 20..21)
    reg [15:0] dir_clus_lo;            // low 16 bits of file start cluster (offsets 26..27)
    reg [31:0] dir_file_size;          // accumulated file size bytes (offsets 28..31)
    reg [2:0]  valid_rom_cnt;          // number of valid .ch8/.xo8 files seen so far
    reg        rom_found;              // asserted once valid_rom_cnt matches latched_game_sel
    reg [31:0] file_size;              // selected rom length (capped to max_rom_bytes)
    reg [31:0] bytes_copied;           // total rom bytes written to ram_64k so far
    reg [31:0] fat_word_acc;           // assembled 32-bit little-endian fat32 cluster entry
    reg [1:0]  fat_byte_idx;           // byte counter (0..3) while reading a 32-bit fat entry
    reg [8:0]  fat_target_byte_in_sec; // byte offset (0..511) inside fat sector for curr_clus

    // fat32 byte-offset helpers for next cluster lookup
    wire [31:0] fat_entry_byte_off = {curr_clus[29:0], 2'b00};
    wire [31:0] fat_entry_lba      = fat_begin_lba + (fat_entry_byte_off >> 9);
    wire [8:0]  fat_entry_sec_off  = fat_entry_byte_off[8:0];

    // assembles 4 little-endian bytes into a 32-bit word
    function [31:0] le32;
        input [7:0] b0, b1, b2, b3;
        begin
            le32 = {b3, b2, b1, b0};
        end
    endfunction

    // applies default or per-game profile for colors, ipf speed, and extra flags
    task apply_rom_profile;
        input [2:0] sel;
        integer b_idx;
        begin
            rom_ipf         <= DEFAULT_IPF;
            rom_extra_flags <= DEFAULT_FLAGS;
            for (b_idx = 0; b_idx < (4 * COLOR_W); b_idx = b_idx + 1) begin
                if (b_idx < 48)
                    rom_colors[b_idx] <= DEFAULT_COLORS_12[b_idx];
                else
                    rom_colors[b_idx] <= 1'b0;
            end

            // example hooks for high-ipf games (500-1000 ipf) or custom profiles by game_sel:
            // case (sel)
            //     3'd1: rom_ipf <= 16'd500;
            //     3'd2: rom_ipf <= 16'd1000;
            //     default: ;
            // endcase
        end
    endtask

    // synchronous fat32 parser and ram_64k rom streamer
    always @(posedge clk) begin
        // default 1-cycle strobes low each clock cycle
        read_start <= 1'b0;
        load_we    <= 1'b0;

        if (!sys_rst_n) begin
            // reset all bootloader, fat32, config, and ram write registers
            bl_state               <= BL_IDLE;
            sys_rst_n_prev         <= 1'b0;
            latched_game_sel       <= 3'd0;
            fat_phase              <= FAT_PHASE_MBR_OR_VBR;
            partition_lba          <= 32'd0;
            sec_per_clus           <= 8'd0;
            rsvd_sec_cnt           <= 16'd0;
            num_fats               <= 8'd0;
            fat_sz_32              <= 32'd0;
            root_clus              <= 32'd2;
            fat_begin_lba          <= 32'd0;
            cluster_begin_lba      <= 32'd0;
            curr_clus              <= 32'd2;
            clus_sec_idx           <= 8'd0;
            dir_entry_byte         <= 5'd0;
            dir_byte0              <= 8'd0;
            dir_ext0               <= 8'd0;
            dir_ext1               <= 8'd0;
            dir_ext2               <= 8'd0;
            dir_attr               <= 8'd0;
            dir_clus_hi            <= 16'd0;
            dir_clus_lo            <= 16'd0;
            dir_file_size          <= 32'd0;
            valid_rom_cnt          <= 3'd0;
            rom_found              <= 1'b0;
            file_size              <= 32'd0;
            bytes_copied           <= 32'd0;
            fat_word_acc           <= 32'd0;
            fat_byte_idx           <= 2'd0;
            fat_target_byte_in_sec <= 9'd0;
            target_lba             <= 32'd0;
            load_addr              <= ROM_BASE_ADDR;
            load_data              <= 8'd0;
            load_done              <= 1'b0;
            apply_rom_profile(3'd0);
        end else begin
            sys_rst_n_prev <= sys_rst_n;

            case (bl_state)
                // bl_idle: latch game_sel and rom profile on reset release, then start at lba 0
                BL_IDLE: begin
                    load_done <= 1'b0;
                    if (!sys_rst_n_prev && sys_rst_n) begin
                        latched_game_sel <= game_sel;
                        fat_phase        <= FAT_PHASE_MBR_OR_VBR;
                        partition_lba    <= 32'd0;
                        bytes_copied     <= 32'd0;
                        rom_found        <= 1'b0;
                        apply_rom_profile(game_sel);
                    end
                    if (card_ready && !sector_busy) begin
                        target_lba <= 32'd0;
                        bl_state   <= BL_REQ_SEC;
                    end
                end

                // bl_req_sec: reset per-sector byte counters and pulse read_start for target_lba
                BL_REQ_SEC: begin
                    if (!sector_busy && !read_start) begin
                        dir_entry_byte <= 5'd0;
                        fat_byte_idx   <= 2'd0;
                        read_start     <= 1'b1;
                        bl_state       <= BL_WAIT_SEC;
                    end
                end

                // bl_wait_sec: parse incoming sector bytes as data_byte_en pulses and advance on sector_done
                BL_WAIT_SEC: begin
                    if (data_byte_en) begin
                        case (fat_phase)
                            // check partition 1 start lba at 0x1c6..0x1c9 if sector 0 is an mbr
                            FAT_PHASE_MBR_OR_VBR: begin
                                if (data_byte_idx == 10'h1c6) partition_lba[7:0]   <= data_byte;
                                if (data_byte_idx == 10'h1c7) partition_lba[15:8]  <= data_byte;
                                if (data_byte_idx == 10'h1c8) partition_lba[23:16] <= data_byte;
                                if (data_byte_idx == 10'h1c9) partition_lba[31:24] <= data_byte;
                            end

                            // extract fat32 volume parameters from vbr
                            FAT_PHASE_VBR: begin
                                if (data_byte_idx == 10'h0d) sec_per_clus       <= data_byte;
                                if (data_byte_idx == 10'h0e) rsvd_sec_cnt[7:0]  <= data_byte;
                                if (data_byte_idx == 10'h0f) rsvd_sec_cnt[15:8] <= data_byte;
                                if (data_byte_idx == 10'h10) num_fats           <= data_byte;
                                if (data_byte_idx == 10'h24) fat_sz_32[7:0]     <= data_byte;
                                if (data_byte_idx == 10'h25) fat_sz_32[15:8]    <= data_byte;
                                if (data_byte_idx == 10'h26) fat_sz_32[23:16]   <= data_byte;
                                if (data_byte_idx == 10'h27) fat_sz_32[31:24]   <= data_byte;
                                if (data_byte_idx == 10'h2c) root_clus[7:0]     <= data_byte;
                                if (data_byte_idx == 10'h2d) root_clus[15:8]    <= data_byte;
                                if (data_byte_idx == 10'h2e) root_clus[23:16]   <= data_byte;
                                if (data_byte_idx == 10'h2f) root_clus[31:24]   <= data_byte;
                            end

                            // scan 32-byte root directory entries for latched_game_sel-th .ch8/.xo8 file
                            FAT_PHASE_ROOT_DIR: begin
                                if (!rom_found) begin
                                    case (dir_entry_byte)
                                        5'd0:  dir_byte0            <= data_byte;
                                        5'd8:  dir_ext0             <= data_byte;
                                        5'd9:  dir_ext1             <= data_byte;
                                        5'd10: dir_ext2             <= data_byte;
                                        5'd11: dir_attr             <= data_byte;
                                        5'd20: dir_clus_hi[7:0]     <= data_byte;
                                        5'd21: dir_clus_hi[15:8]    <= data_byte;
                                        5'd26: dir_clus_lo[7:0]     <= data_byte;
                                        5'd27: dir_clus_lo[15:8]    <= data_byte;
                                        5'd28: dir_file_size[7:0]   <= data_byte;
                                        5'd29: dir_file_size[15:8]  <= data_byte;
                                        5'd30: dir_file_size[23:16] <= data_byte;
                                        5'd31: begin
                                            if (dir_byte0 != 8'h00 && dir_byte0 != 8'he5 &&
                                                dir_byte0 != 8'h2e && dir_byte0 != 8'h5f &&
                                                ((dir_attr & 8'h1e) == 8'h00) &&
                                                (((dir_ext0 == "C") && (dir_ext1 == "H") && (dir_ext2 == "8")) ||
                                                 ((dir_ext0 == "X") && (dir_ext1 == "O") && (dir_ext2 == "8")))) begin
                                                if (valid_rom_cnt == latched_game_sel) begin
                                                    curr_clus <= {dir_clus_hi, dir_clus_lo};
                                                    file_size <= (le32(dir_file_size[7:0], dir_file_size[15:8], dir_file_size[23:16], data_byte) > MAX_ROM_BYTES)
                                                                 ? MAX_ROM_BYTES
                                                                 : le32(dir_file_size[7:0], dir_file_size[15:8], dir_file_size[23:16], data_byte);
                                                    rom_found <= 1'b1;
                                                end else begin
                                                    valid_rom_cnt <= valid_rom_cnt + 3'd1;
                                                end
                                            end
                                        end
                                        default: ;
                                    endcase
                                    dir_entry_byte <= dir_entry_byte + 5'd1;
                                end
                            end

                            // stream selected rom bytes into ram_64k starting at rom_base_addr
                            FAT_PHASE_FILE_DATA: begin
                                if (bytes_copied < file_size) begin
                                    load_we      <= 1'b1;
                                    load_addr    <= ROM_BASE_ADDR + bytes_copied[15:0];
                                    load_data    <= data_byte;
                                    bytes_copied <= bytes_copied + 32'd1;
                                end
                            end

                            // assemble 32-bit little-endian fat32 entry for next cluster
                            FAT_PHASE_FAT_LOOKUP: begin
                                if (data_byte_idx[8:0] == fat_target_byte_in_sec) begin
                                    case (fat_byte_idx)
                                        2'd0: fat_word_acc[7:0]   <= data_byte;
                                        2'd1: fat_word_acc[15:8]  <= data_byte;
                                        2'd2: fat_word_acc[23:16] <= data_byte;
                                        2'd3: fat_word_acc[31:24] <= data_byte;
                                    endcase
                                    fat_byte_idx <= fat_byte_idx + 2'd1;
                                end
                            end

                            default: ;
                        endcase
                    end

                    // decide next lba or completion once the 512-byte sector read finishes
                    if (sector_done) begin
                        case (fat_phase)
                            FAT_PHASE_MBR_OR_VBR: begin
                                fat_phase  <= FAT_PHASE_VBR;
                                target_lba <= partition_lba;
                                bl_state   <= BL_REQ_SEC;
                            end

                            FAT_PHASE_VBR: begin
                                fat_begin_lba     <= partition_lba + {16'd0, rsvd_sec_cnt};
                                cluster_begin_lba <= partition_lba + {16'd0, rsvd_sec_cnt} +
                                                     ({24'd0, num_fats} * fat_sz_32);
                                curr_clus         <= root_clus;
                                clus_sec_idx      <= 8'd0;
                                valid_rom_cnt     <= 3'd0;
                                rom_found         <= 1'b0;
                                fat_phase         <= FAT_PHASE_ROOT_DIR;
                                target_lba        <= partition_lba + {16'd0, rsvd_sec_cnt} +
                                                     ({24'd0, num_fats} * fat_sz_32) +
                                                     ((root_clus - 32'd2) * {24'd0, sec_per_clus});
                                bl_state          <= BL_REQ_SEC;
                            end

                            FAT_PHASE_ROOT_DIR: begin
                                if (rom_found) begin
                                    bytes_copied <= 32'd0;
                                    clus_sec_idx <= 8'd0;
                                    fat_phase    <= FAT_PHASE_FILE_DATA;
                                    target_lba   <= cluster_begin_lba +
                                                    ((({dir_clus_hi, dir_clus_lo}) - 32'd2) * {24'd0, sec_per_clus});
                                    bl_state     <= BL_REQ_SEC;
                                end else if (clus_sec_idx + 8'd1 < sec_per_clus) begin
                                    clus_sec_idx <= clus_sec_idx + 8'd1;
                                    target_lba   <= target_lba + 32'd1;
                                    bl_state     <= BL_REQ_SEC;
                                end else begin
                                    load_done <= 1'b1;
                                    bl_state  <= BL_DONE;
                                end
                            end

                            FAT_PHASE_FILE_DATA: begin
                                if (bytes_copied >= file_size) begin
                                    load_done <= 1'b1;
                                    bl_state  <= BL_DONE;
                                end else if (clus_sec_idx + 8'd1 < sec_per_clus) begin
                                    clus_sec_idx <= clus_sec_idx + 8'd1;
                                    target_lba   <= target_lba + 32'd1;
                                    bl_state     <= BL_REQ_SEC;
                                end else begin
                                    fat_target_byte_in_sec <= fat_entry_sec_off;
                                    fat_byte_idx           <= 2'd0;
                                    fat_phase              <= FAT_PHASE_FAT_LOOKUP;
                                    target_lba             <= fat_entry_lba;
                                    bl_state               <= BL_REQ_SEC;
                                end
                            end

                            FAT_PHASE_FAT_LOOKUP: begin
                                if ((fat_word_acc & 32'h0fff_ffff) >= 32'h0fff_fff8 ||
                                    (fat_word_acc & 32'h0fff_ffff) < 32'h0000_0002) begin
                                    load_done <= 1'b1;
                                    bl_state  <= BL_DONE;
                                end else begin
                                    curr_clus    <= (fat_word_acc & 32'h0fff_ffff);
                                    clus_sec_idx <= 8'd0;
                                    fat_phase    <= FAT_PHASE_FILE_DATA;
                                    target_lba   <= cluster_begin_lba +
                                                    (((fat_word_acc & 32'h0fff_ffff) - 32'd2) * {24'd0, sec_per_clus});
                                    bl_state     <= BL_REQ_SEC;
                                end
                            end

                            default: begin
                                load_done <= 1'b1;
                                bl_state  <= BL_DONE;
                            end
                        endcase
                    end
                end

                // bl_done: rom transfer finished; keep load_done asserted
                BL_DONE: begin
                    load_done <= 1'b1;
                end

                default: bl_state <= BL_IDLE;
            endcase
        end
    end

endmodule
