`timescale 1ns/1ps
module video_out_tb(  

);
    reg clk = 0;
    always #5 clk = ~clk;
    reg pix_en = 0;
    reg [9:0] hcount = 0, vcount = 0;
    reg video_on = 1, hsync_n = 1, vsync_n = 1;
    reg [1:0] palette_sel = 0;
    wire [12:0] fb_addr;
    reg [1:0] fb_pixel = 0;
    wire [3:0] vga_r, vga_g, vga_b;
    wire vga_hs, vga_vs;

    video_out dut (clk, pix_en, hcount, vcount, video_on, hsync_n, vsync_n, fb_addr, 
        fb_pixel, palette_sel, vga_r, vga_g, vga_b,
        vga_hs, vga_vs);

    // Mock a synchronous framebuffer (the data is address modulo four).
    always @(posedge clk) fb_pixel <= fb_addr[1:0];

    integer errors = 0;
    integer pal, color;

    // Exact palette from the previously supplied video_out.v.
    function [11:0] rgb_for;
        input [1:0] p, c;
        begin
            case ({p,c})
                4'h0: rgb_for=12'h000; 4'h1: rgb_for=12'h777;
                4'h2: rgb_for=12'hBBB; 4'h3: rgb_for=12'hFFF;
                4'h4: rgb_for=12'h000; 4'h5: rgb_for=12'h050;
                4'h6: rgb_for=12'h0A0; 4'h7: rgb_for=12'h0F0;
                4'h8: rgb_for=12'h000; 4'h9: rgb_for=12'h850;
                4'hA: rgb_for=12'hC80; 4'hB: rgb_for=12'hFC0;
                4'hC: rgb_for=12'hDDD; 4'hD: rgb_for=12'h999;
                4'hE: rgb_for=12'h555; 4'hF: rgb_for=12'h000;
            endcase
        end
    endfunction

    task check_pixel;
        input [9:0] h, v;
        input visible, hs, vs;
        input [1:0] p;
        reg in_game;
        reg [12:0] expected_addr;
        reg [11:0] expected_rgb;
        begin
            @(negedge clk);
            hcount = h; vcount = v;
            video_on = visible; hsync_n = hs; vsync_n = vs;
            palette_sel = p;
            pix_en = 1;
            in_game = visible && (v >= 80) && (v < 400) && (h < 640);
            expected_addr = in_game ? ((v-80)/5)*128 + h/5 : 0;
            expected_rgb = in_game ? rgb_for(p, expected_addr[1:0]) : 12'h000;
            #1;
            // The scan address outside the visible game region is don't-care.
            if (in_game && fb_addr !== expected_addr) begin
                errors = errors + 1;
                $display("FAIL video address: (%0d,%0d) got %0d expected %0d",
                         h,v,fb_addr,expected_addr);
            end
            // Exactly one board-clock edge aligns sync and RAM color.
            @(posedge clk); #1;
            if ({vga_r,vga_g,vga_b} !== expected_rgb ||
                vga_hs !== hs || vga_vs !== vs) begin
                errors = errors + 1;
                $display("FAIL video output: (%0d,%0d) palette=%0d RGB=%h expected=%h HS=%b VS=%b",
                         h,v,p,{vga_r,vga_g,vga_b},expected_rgb,vga_hs,vga_vs);
            end
            // Hold the physical pixel for the other three board clocks.
            @(negedge clk); pix_en = 0;
            repeat (3) @(posedge clk);
            #1;
            if ({vga_r,vga_g,vga_b} !== expected_rgb ||
                vga_hs !== hs || vga_vs !== vs) begin
                errors = errors + 1;
                $display("FAIL: h=$d v=%d RGB=%d expected", h, v, {vga_g,  vga_b}, expected_rgb);
            end else begin
                $display("PASS: h=%d v=%d palettle=%d RGB=%", h, v, p, {vga_r, vga_g,  vga_b} );
            end
        end
    endtask

    initial begin
        // All 16 palette entries.
        for (pal=0; pal<4; pal=pal+1)
            for (color=0; color<4; color=color+1)
                check_pixel(color*5,80,1,1,1,pal);

        // Scaling and boundaries.
        check_pixel(0,79,1,1,1,3);    // top border always black
        check_pixel(0,80,1,1,1,3);
        check_pixel(4,84,1,1,1,3);    // still framebuffer (0,0)
        check_pixel(5,85,1,1,1,0);    // framebuffer (1,1), address 129
        check_pixel(639,399,1,1,1,2); // last address 8191
        check_pixel(639,400,1,1,1,3); // bottom border
        check_pixel(0,479,1,1,1,3);
        check_pixel(640,100,0,1,1,3); // horizontal blanking
        check_pixel(656,100,0,0,1,3); // HS active low
        check_pixel(752,100,0,1,1,3);
        check_pixel(0,490,0,1,0,3);   // VS active low
        check_pixel(0,492,0,1,1,3);
        check_pixel(5,80,1,1,1,0);    // return to visible pixels

        if (errors == 0) $display("PASS video_out_tb: scaling, palettes, blanking and sync");
        else $display("FAIL video_out_tb: %0d errors", errors);
        $finish;
    end
endmodule
