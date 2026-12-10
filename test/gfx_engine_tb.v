`timescale 1ns/1ps
`default_nettype none 
module gfx_engine_tb(

);
    reg clk = 0;
    always #5 clk = ~clk;

    reg rst = 1, start = 0;
    reg [2:0] cmd = 0;
    reg [7:0] x = 0, y = 0;
    reg [3:0] n = 0;
    reg [15:0] i_addr = 0;
    reg hires = 1;
    reg [1:0] plane = 0;
    wire busy, collision;
    wire [15:0] mem_addr;
    reg [7:0] mem_read_data;
    wire [12:0] fb_addr;
    wire [1:0] fb_write_en, fb_write_data, fb_read_data;

    gfx_engine dut (clk, rst, start, cmd,
        x, y, n, i_addr, hires, plane, busy, collision, mem_addr, 
        mem_read_data, fb_addr, fb_write_en,
        fb_write_data, fb_read_data);

    // Use the real framebuffer, including its one-clock read delay.
    reg [12:0] scan_addr = 0;
    wire [1:0] scan_read_data;
    framebuffer fb (
        .clk(clk), 
        .draw_addr(fb_addr), 
        .draw_write_en(fb_write_en), 
        .draw_write_data(fb_write_dat), 
        .draw_read_data(fb_read_data), 
        .scan_addr(scan_addr), 
        .scan_read_data(scan_read_data)
        );

    // Mock the CPU's sprite RAM. No CPU or mem.v required.
    reg [7:0] sprite_ram [0:65535];
    always @(posedge clk)
        mem_read_data <= sprite_ram[mem_addr];

    // Independent software-style reference framebuffer.
    reg [1:0] expected [0:8191];
    reg [1:0] snapshot [0:8191];
    reg expected_collision;
    integer errors = 0, tests = 0, j;

    // Model the intended graphics behavior, not the DUT's FSM.
    // Uses logical coordinates, full 2x2 blocks and a snapshot for scroll.
    task model_command;
        input [2:0] c;
        input [7:0] sx, sy;
        input [3:0] rows;
        input [15:0] base;
        input high;
        input [1:0] mask;
        integer addr, p, r, col, w, h, scale, ptr;
        integer lx, ly, dx, dy, source_x, source_y, shift_x, shift_y;
        integer a, b;
        reg [7:0] data_byte;
        begin
            expected_collision = 0;
            scale = high ? 1 : 2;
            if (c == 0) begin
                for (addr=0; addr<8192; addr=addr+1)
                    expected[addr] = expected[addr] & ~mask;
            end
            else if (c == 1) begin
                w = (rows == 0) ? 16 : 8;
                h = (rows == 0) ? 16 : rows;
                ptr = base;
                for (p=0; p<2; p=p+1) begin
                    if (mask[p]) begin
                        for (r=0; r<h; r=r+1) begin
                            for (col=0; col<w; col=col+1) begin
                                if (col % 8 == 0) begin
                                    data_byte = sprite_ram[ptr];
                                    ptr = (ptr+1) % 65536;
                                end
                                if (data_byte[7-(col%8)]) begin
                                    lx = (sx+col) % (128/scale);
                                    ly = (sy+r) % (64/scale);
                                    for (b=0; b<scale; b=b+1)
                                        for (a=0; a<scale; a=a+1) begin
                                            addr = (ly*scale+b)*128 + lx*scale+a;
                                            if (expected[addr][p])
                                                expected_collision = 1;
                                            expected[addr][p] = ~expected[addr][p];
                                        end
                                end
                            end
                        end
                    end
                end
            end
            else if (c >= 2 && c <= 5) begin
                // Match the earlier RTL: scroll distances are in logical pixels.
                shift_x = 0; shift_y = 0;
                case (c)
                    2: shift_y = rows*scale;
                    3: shift_x = 4*scale;
                    4: shift_x = -4*scale;
                    5: shift_y = -rows*scale;
                endcase
                for (addr=0; addr<8192; addr=addr+1)
                    snapshot[addr] = expected[addr];
                for (addr=0; addr<8192; addr=addr+1) begin
                    dx = addr % 128; dy = addr / 128;
                    source_x = dx-shift_x; source_y = dy-shift_y;
                    if (source_x < 0 || source_x >= 128 ||
                        source_y < 0 || source_y >= 64)
                        expected[addr] = snapshot[addr] & ~mask;
                    else
                        expected[addr] = (snapshot[addr] & ~mask) |
                            (snapshot[source_y*128+source_x] & mask);
                end
            end
        end
    endtask

    task run_command;
        input [8*80-1:0] label_text;
        input [2:0] c;
        input [7:0] sx, sy;
        input [3:0] rows;
        input [15:0] base;
        input high;
        input [1:0] mask;
        integer cycles, addr, mismatches, before_errors;
        begin
            tests = tests + 1;
            before_errors = errors;
            model_command(c,sx,sy,rows,base,high,mask);

            @(negedge clk);
            if (busy !== 1'b0) begin
                $display("FAIL %0s: engine not idle",label_text);
                $finish;
            end
            cmd=c; x=sx; y=sy; n=rows; i_addr=base;
            hires=high; plane=mask; start=1;

            // Give the DUT one rising edge to capture the command.
            @(negedge clk);
            start=0;
            if (busy !== 1'b1) begin
                errors=errors+1;
                $display("FAIL %0s: busy did not assert",label_text);
            end

            // Deliberately change inputs after capture; saved values must be used.
            cmd=7; x=255; y=255; n=15; i_addr=16'hFFFF;
            hires=~high; plane=0;

            cycles=0;
            while (busy === 1'b1 && cycles < 100000) begin
                @(negedge clk);
                cycles=cycles+1;
            end
            if (busy !== 1'b0) begin
                $display("FAIL %0s: timeout or unknown busy",label_text);
                $finish;
            end
            if (c == 1 && collision !== expected_collision) begin
                errors=errors+1;
                $display("FAIL %0s: collision=%b expected=%b",
                    label_text,collision,expected_collision);
            end

            // Compare EVERY framebuffer pixel through the public scan port.
            mismatches=0;
            for (addr=0; addr<8192; addr=addr+1) begin
                @(negedge clk); scan_addr=addr;
                @(posedge clk); #1;
                if (scan_read_data !== expected[addr]) begin
                    if (mismatches < 8)
                        $display("FAIL %0s: pixel (%0d,%0d) addr=%0d got=%b expected=%b",
                            label_text,addr%128,addr/128,addr,
                            scan_read_data,expected[addr]);
                    mismatches=mismatches+1;
                end
            end
            if (mismatches != 0) begin
                errors=errors+1;
                $display("FAIL %0s: %0d incorrect pixels",label_text,mismatches);
            end
            if (errors == before_errors)
                $display("PASS %0s (%0d busy cycles)",label_text,cycles);
        end
    endtask

    initial begin
        // Expected initial image is zero after our first full CLEAR.
        for (j=0; j<8192; j=j+1) expected[j]=0;
        for (j=0; j<65536; j=j+1) sprite_ram[j]=0;
        sprite_ram[16'h0200]=8'h81; // first and last bits
        sprite_ram[16'h0201]=8'h40;
        sprite_ram[16'h0300]=8'hA0; // plane 1 row 0
        sprite_ram[16'h0301]=8'h80; // plane 1 row 1
        sprite_ram[16'h0302]=8'h60; // plane 2 row 0
        sprite_ram[16'h0303]=8'h01; // plane 2 row 1
        // 16x16 sprites, distinct bytes including second byte of each row.
        for (j=0; j<64; j=j+1)
            sprite_ram[16'h0400+j]=(j*37+19) & 8'hFF;
        sprite_ram[16'h0500]=8'hE1;
        sprite_ram[16'h0501]=8'hFF;
        sprite_ram[16'h0502]=8'h92; // nonzero second-plane seed
        sprite_ram[16'h0503]=8'h44;

        repeat (3) @(negedge clk);
        rst=0;
        if (busy !== 1'b0 || collision !== 1'b0) begin
            errors=errors+1;
            $display("FAIL reset status");
        end

        run_command("clear both planes",       0,0,0,0,0,1,3);
        run_command("hires sprite and wrap",   1,126,63,2,16'h0200,1,1);
        run_command("XOR erase and collision", 1,126,63,2,16'h0200,1,1);
        run_command("lores 2x2 and wrap",      1,255,255,2,16'h0200,0,1);
        run_command("lores XOR collision",    1,255,255,2,16'h0200,0,1);
        run_command("draw both planes",       1,10,10,2,16'h0300,1,3);
        run_command("clear plane 1 only",     0,0,0,0,0,1,1);
        run_command("draw plane 2 only",      1,10,10,2,16'h0300,1,2);
        run_command("plane mask zero draw",   1,8,8,2,16'h0300,1,0);
        run_command("plane mask zero clear",  0,0,0,0,0,1,0);
        run_command("clear for large sprite", 0,0,0,0,0,1,3);
        run_command("16x16 both planes",      1,120,60,0,16'h0400,1,3);
        run_command("16x16 XOR collision",    1,120,60,0,16'h0400,1,3);
        run_command("16x16 lores wrap",       1,60,29,0,16'h0400,0,3);
        run_command("clear for scroll",       0,0,0,0,0,1,3);

        // Asymmetric pattern near edges and overlapping planes.
        run_command("seed top left",         1,1,1,2,16'h0500,1,3);
        run_command("seed bottom right",     1,124,62,2,16'h0500,1,1);
        run_command("scroll right plane 1",   3,0,0,0,0,1,1);
        run_command("scroll down both",      2,0,0,3,0,1,3);
        run_command("scroll left plane 2",   4,0,0,0,0,1,2);
        run_command("scroll up both",        5,0,0,5,0,1,3);
        run_command("zero distance scroll",  2,0,0,0,0,1,3);
        run_command("zero mask scroll",      3,0,0,0,0,1,0);
        run_command("clear for lores scroll",0,0,0,0,0,0,3);
        run_command("lores scroll seed",     1,5,4,2,16'h0500,0,3);
        run_command("lores scroll right",    3,0,0,0,0,0,3);
        run_command("lores scroll down",     2,0,0,3,0,0,3);
        run_command("lores scroll left",     4,0,0,0,0,0,3);
        run_command("lores scroll up",       5,0,0,2,0,0,3);
        run_command("final clear",            0,0,0,0,0,1,3);

        if (errors==0) $display("PASS gfx_engine_tb: all %0d command tests passed",tests);
        else $display("FAIL gfx_engine_tb: %0d errors across %0d commands",errors,tests);
        $finish;
    end

    // Prevent an accidental infinite simulation.
    initial begin
        #100000000;
        $display("FAIL gfx_engine_tb: global timeout (100 ms)");
        $finish;
    end
endmodule
// Run all Tcl Console 
`default_nettype wire 
