`timescale 1ns/1ps
module vga_sync_tb(

);
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst = 1, pix_en = 0;
    wire [9:0] hcount, vcount;
    wire video_on, hsync_n, vsync_n;

    vga_sync dut (clk, rst, pix_en,
        hcount, vcount, video_on,
        hsync_n, vsync_n);


    integer errors = 0;
    integer h = 0, v = 0;
    integer cycle, visible_ticks = 0, hs_low = 0, vs_low = 0;
    task check_outputs;
        begin
            if (hcount !== h[9:0] || vcount !== v[9:0] ||
                video_on !== ((h < 640) && (v < 480)) ||
                hsync_n !== !((h >= 656) && (h < 752)) ||
                vsync_n !== !((v >= 490) && (v < 492))) begin
                if (errors < 10)
                    $display("FAIL VGA: expected (%0d,%0d), got (%0d,%0d), video=%b HS=%b VS=%b",
                             h, v, hcount, vcount, video_on, hsync_n, vsync_n);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        $display("Starting VGA Testbench"); 
        repeat (2) @(posedge clk);
        #1; check_outputs;
        @(negedge clk); rst = 0;

        // One whole 800 x 525 frame; one pix_en every four board clocks.
        // Check every clock, including the three cycles when counters hold.
        for (cycle = 0; cycle < 800*525*4; cycle = cycle + 1) begin
            pix_en = ((cycle % 4) == 3);
            @(posedge clk);
            if (pix_en) begin
                if (h == 799) begin
                    h = 0;
                    if (v == 524) v = 0;
                    else v = v + 1;
                end else h = h + 1;
            end
            #1; check_outputs;
            if(pix_en && hcount == 799)
                $display("completed VGA line %d", vcount);
            if (pix_en) begin
                if (video_on === 1'b1) visible_ticks = visible_ticks + 1;
                if (hsync_n === 1'b0) hs_low = hs_low + 1;
                if (vsync_n === 1'b0) vs_low = vs_low + 1;
            end
            @(negedge clk);
        end

        // A whole frame must wrap to (0,0).
        if (hcount !== 10'd0 || vcount !== 10'd0 ||
            visible_ticks != 640*480 || hs_low != 96*525 ||
            vs_low != 2*800) begin
            errors = errors + 1;
            $display("FAIL VGA frame counts: visible=%0d HS low=%0d VS low=%0d",
                     visible_ticks, hs_low, vs_low);
        end

        // Verify reset also works after counters have advanced.
        pix_en = 1;
        repeat (7) @(negedge clk);
        rst = 1; pix_en = 0;
        @(posedge clk); #1;
        h = 0; v = 0; check_outputs;

        if (errors == 0) $display("PASS vga_sync_tb: full frame, enable, sync and reset");
        else $display("FAIL vga_sync_tb: %0d errors", errors);
        $finish;
    end
endmodule
// Have Tcl Console run all because the simulation doesn't run long enough for the if statments to be reached 