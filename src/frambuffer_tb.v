`timescale 1ns / 1ps

module framebuffer_tb(
  
    );
    
    reg clk = 0;
    always #5 clk = ~clk;
    reg [12:0] draw_addr = 0;
    reg [1:0] draw_write_en = 0;
    reg [1:0] draw_write_data = 0;
    wire [1:0] draw_read_data;
    reg [12:0] scan_addr = 0;
    wire [1:0] scan_read_data;
    
    framebuffer dut (clk, draw_addr, 
    draw_write_en, draw_write_data, draw_read_data, scan_addr, scan_read_data);
        
        
    initial begin
        // Write both planes
        @(negedge clk);
        draw_addr = 13'd10;
        draw_write_en = 2'b11;
        draw_write_data = 2'b11;
        scan_addr = 13'd10;




        @(negedge clk);
        draw_write_en = 2'b00;




        repeat (2) @(negedge clk);




        if (scan_read_data !== 2'b11)
            $display("FAIL: Write both planes");
        else
            $display("PASS: Write both planes");




        // Clear only plane 1
        draw_write_en = 2'b01;
        draw_write_data = 2'b00;




        @(negedge clk);
        draw_write_en = 2'b00;




        repeat (2) @(negedge clk);




        if (scan_read_data !== 2'b10)
            $display("FAIL: Selective clear");
        else
            $display("PASS: Selective clear");




        // Clear only plane 2
        draw_write_en = 2'b10;
        draw_write_data = 2'b00;
        @(negedge clk);
        draw_write_en = 2'b00;
        repeat (2) @(negedge clk);


        if (scan_read_data !== 2'b00)
            $display("FAIL: Clear plane 2");
        else
            $display("PASS: Clear plane 2");


        $finish;
    end


endmodule
