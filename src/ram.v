// ram module for chip-8 / xo-chip
// provides 65,536 bytes of byte-addressed storage across 0000-FFFF,
// arbitrating sd_loader writes during boot and cpu writes once load_done is 1,
// with 1-cycle synchronous read ports for cpu and graphics

module RAM (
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

    // Synchronous write arbitration and 1-cycle synchronous read ports
    always @(posedge clk) begin
        // Branch A: Loader write takes priority while !load_done so ROM image loads cleanly
        if (!load_done && load_we) begin
            mem[load_addr] <= load_data;
        // Branch B: CPU runtime write runs only after reset release and load_done == 1
        end else if (sys_rst_n && load_done && cpu_write_en) begin
            mem[cpu_addr] <= cpu_write_data;
        end

        // Branch C: Unconditional 1-cycle synchronous reads for CPU and graphics ports
        cpu_read_data <= mem[cpu_addr];
        gfx_read_data <= mem[gfx_addr];
    end

endmodule