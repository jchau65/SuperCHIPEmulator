// ram module for chip-8 / xo-chip
// provides 65,536 bytes of byte-addressed storage across 0000-FFFF,
// arbitrating sd_loader writes during boot and cpu writes once load_done is 1,
// with 1-cycle synchronous read ports for cpu and graphics
//
// Written as a simple dual-port RAM so Vivado can map it onto block RAM:
//   port A: one address (loader while !load_done, CPU after), read + write
//   port B: graphics, read only
// (The old version wrote at load_addr but read at cpu_addr, i.e. three addresses,
//  which block RAM can't do.)
//
// 0x000-0x0EF is preloaded with the fonts from font.mem (see src/cpu_lut.v for the layout).

module RAM #(
    // optional built-in program, loaded at 0x200 when the bitstream is programmed
    // (used when console_top.BOOT_FROM_SD = 0). "" = none.
    parameter ROM_FILE = ""
) (
    // Clocks, reset, and loader handshake
    input  wire        clk,            // 100 MHz system clock driving synchronous writes/reads
    input  wire        sys_rst_n,      // Active-low reset gating CPU runtime writes
    input  wire        load_done,      // High once sd_loader finishes writing ROM into RAM

    // SD loader write interface (active during boot while !load_done)
    input  wire        load_we,        // 1-cycle write enable for each ROM byte from sd_loader
    input  wire [15:0] load_addr,      // 16-bit target byte address in RAM (e.g., 16'h0200+)
    input  wire [7:0]  load_data,      // 8-bit ROM payload byte written by sd_loader

    // CPU read/write interface (1-cycle synchronous read latency)
    input  wire [15:0] cpu_addr,       // 16-bit byte address requested by CPU (mem_addr)
    input  wire [7:0]  cpu_write_data, // 8-bit byte written by CPU (mem_write_data)
    input  wire        cpu_write_en,   // Active-high CPU write enable (mem_write_en)
    output reg  [7:0]  cpu_read_data,  // 8-bit byte returned 1 clk after cpu_addr

    // Graphics / external read-only interface (1-cycle synchronous read latency)
    input  wire [15:0] gfx_addr,       // 16-bit byte address for graphics/display/audio reads
    output reg  [7:0]  gfx_read_data   // 8-bit byte returned 1 clk after gfx_addr
);

    // 64 KB byte-addressed backing array spanning addresses 16'h0000..16'hFFFF
    reg [7:0] mem [0:65535];

    initial begin
        $readmemh("font.mem", mem, 16'h0000, 16'h00EF);
        if (ROM_FILE != "")
            $readmemh(ROM_FILE, mem, 16'h0200);
    end

    // // Port A: loader owns it until load_done, then the CPU
    // wire [15:0] addr_a = load_done ? cpu_addr       : load_addr;
    // wire [7:0]  data_a = load_done ? cpu_write_data : load_data;
    // wire        we_a   = load_done ? (sys_rst_n && cpu_write_en) : load_we;

    always @(posedge clk) begin
        if (we_a)
            mem[addr_a] <= data_a;
        cpu_read_data <= mem[addr_a];
    end

    // Port B: graphics, read only
    always @(posedge clk) begin
        gfx_read_data <= mem[gfx_addr];
    end

    localparam CLEAR_ON_RESET = (ROM_FILE == "");

    reg[15:0] clr_addr = 16'h0200;
    reg [15:0] clr_done = 1'b0;
    always @(posedge clk) begin
        if (sys_rst_n) begin
            clr_addr <= 16'h0200;
            clr_done <= 1'b0;
        end else if (!clr_done) begin
            clr_addr <= clr_addr + 16'd1;
            if (clr_addr == 16'hFFFF) 
            begin clr_done <= 1;
                clr_addr <= 16'h0200;
            end
        end
    end
    wire clearing = CLEAR_ON_RESET && !sys_rst_n && !clr_done;

    wire [15:0] addr_a = clearing ? clr_addr : (load_done ? cpu_addr : load_addr);
    wire [7:0]  data_a = clearing ? clr_addr : (load_done ? cpu_write_data : load_data);
    wire        we_a   = clearing ? clr_addr : (load_done ? (sys_rst_n && cpu_write_en) : load_we);

endmodule
