`timescale 1ns/1ps

// testbench for ram.v (module ram_64k) in pure verilog-2001
// verifies loader writes while !load_done, cpu write gating before load_done,
// and 1-cycle synchronous reads on cpu and graphics ports

module ram_tb;
    reg        clk;
    reg        sys_rst_n;
    reg        load_done;

    reg        load_we;
    reg [15:0] load_addr;
    reg [7:0]  load_data;

    reg [15:0] cpu_addr;
    reg [7:0]  cpu_write_data;
    reg        cpu_write_en;
    wire [7:0] cpu_read_data;

    reg [15:0] gfx_addr;
    wire [7:0] gfx_read_data;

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

    // verify loader write, blocked pre-boot cpu write, and 1-cycle reads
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

        @(posedge clk);
        sys_rst_n <= 1'b1;
        @(posedge clk);

        // stream two rom bytes via bootloader port while load_done is 0
        load_we   <= 1'b1;
        load_addr <= 16'h0200;
        load_data <= 8'h00;
        @(posedge clk);
        load_addr <= 16'h0201;
        load_data <= 8'he0;
        @(posedge clk);
        load_we   <= 1'b0;

        // attempt cpu write while load_done is still 0 (must be ignored)
        cpu_addr       <= 16'h0200;
        cpu_write_data <= 8'hff;
        cpu_write_en   <= 1'b1;
        @(posedge clk);
        cpu_write_en   <= 1'b0;

        // assert load_done and verify 1-cycle synchronous reads
        @(posedge clk);
        load_done <= 1'b1;
        cpu_addr  <= 16'h0200;
        gfx_addr  <= 16'h0201;
        @(posedge clk);
        #1;
        if (cpu_read_data !== 8'h00 || gfx_read_data !== 8'he0) begin
            $display("fail: ram_64k read mismatch (cpu=%h, gfx=%h)", cpu_read_data, gfx_read_data);
            $stop;
        end

        // verify cpu write to extended ram after load_done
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
            $stop;
        end

        $display("pass: ram_tb");
        $finish;
    end
endmodule