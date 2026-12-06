`timescale 1ns/1ps

// testbench for ram
// verifies loader writes during !load_done, cpu write gating until load_done == 1,
// and 1-cycle synchronous reads on cpu and graphics ports

module ram_tb;
    // clock, reset, and boot handshake signals
    reg        clk;
    reg        sys_rst_n;
    reg        load_done;

    // sd_bootloader write port signals
    reg        load_we;
    reg [15:0] load_addr;
    reg [7:0]  load_data;

    // cpu read/write port signals
    reg [15:0] cpu_addr;
    reg [7:0]  cpu_write_data;
    reg        cpu_write_en;
    wire [7:0] cpu_read_data;

    // graphics read-only port signals
    reg [15:0] gfx_addr;
    wire [7:0] gfx_read_data;

    // instantiate ram_64k under test
    ram_64k uut (
        .clk(clk),
        .sys_rst_n(sys_rst_n),
        .load_done(load_done),
        .load_we(load_we),
        .load_addr(load_addr),
        .load_data(load_data),
        .cpu_addr(cpu_addr),
        .cpu_write_data(cpu_write_data),
        .cpu_write_en(cpu_write_en),
        .cpu_read_data(cpu_read_data),
        .gfx_addr(gfx_addr),
        .gfx_read_data(gfx_read_data)
    );

    // 100 mhz clock generator (10 ns period)
    always #5 clk = ~clk;

    // run write arbitration and read latency checks
    initial begin
        clk            = 1'b0;
        sys_rst_n      = 1'b0;
        load_done      = 1'b0;
        load_we        = 1'b0;
        load_addr      = 16'h0200;
        load_data      = 8'h00;
        cpu_addr       = 16'h0200;
        cpu_write_data = 8'h00;
        cpu_write_en   = 1'b0;
        gfx_addr       = 16'h0200;

        // release reset and stream two rom bytes into 0x0200 and 0x0201
        @(posedge clk);
        sys_rst_n <= 1'b1;
        @(posedge clk);
        load_we   <= 1'b1;
        load_addr <= 16'h0200;
        load_data <= 8'h00;
        @(posedge clk);
        load_addr <= 16'h0201;
        load_data <= 8'he0;
        @(posedge clk);
        load_we   <= 1'b0;

        // attempt cpu write before load_done is asserted (should be blocked)
        cpu_addr       <= 16'h0200;
        cpu_write_data <= 8'hff;
        cpu_write_en   <= 1'b1;
        @(posedge clk);
        cpu_write_en   <= 1'b0;

        // assert load_done and verify 1-cycle reads on cpu and graphics ports
        @(posedge clk);
        load_done <= 1'b1;
        cpu_addr  <= 16'h0200;
        gfx_addr  <= 16'h0201;
        @(posedge clk);
        #1;
        if (cpu_read_data !== 8'h00 || gfx_read_data !== 8'he0) begin
            $display("fail: ram_64k read mismatch (cpu=%h, gfx=%h)", cpu_read_data, gfx_read_data);
            $fatal(1);
        end

        // verify cpu write to xo-chip extended space (0x1000) after load_done
        @(posedge clk);
        cpu_addr       <= 16'h1000;
        cpu_write_data <= 8'ha5;
        cpu_write_en   <= 1'b1;
        @(posedge clk);
        cpu_write_en   <= 1'b0;
        cpu_addr       <= 16'h1000;
        @(posedge clk);
        #1;
        if (cpu_read_data !== 8'ha5) begin
            $display("fail: post-load_done cpu write failed (got=%h)", cpu_read_data);
            $fatal(1);
        end

        $display("pass: ram_64k_tb");
        $finish;
    end
endmodule