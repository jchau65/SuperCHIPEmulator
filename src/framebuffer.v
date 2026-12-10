module framebuffer (
    input wire clk,

    // Graphics engine ports
    input wire [12:0] draw_addr,
    input wire [1:0] draw_write_en,
    input wire [1:0] draw_write_data,
    output reg [1:0] draw_read_data,

    // Video output ports
    input wire [12:0] scan_addr,
    output reg [1:0] scan_read_data
);

    // 128 x 64 = 8912 pixels
    reg [1:0] pixels [0:8191];
    
    // Framebuffer- Implemented (Storages pixels with 2 color planes) 
    // I needed help with how to work with 2 color planes because I was 
    //trying to code where it made two separate arrays for each color plane 
    //and then combined the bits together. I gave my code to AI and it suggested 
    //using a 2 bit array within each pixel rather than making 2 planes of 8192 pixels.
    
    // Graphics engine: read and write
    always @(posedge clk) begin

        if (draw_write_en[0])
            pixels[draw_addr][0] <= draw_write_data[0];

        if (draw_write_en[1])
            pixels[draw_addr][1] <= draw_write_data[1];

        draw_read_data <= pixels[draw_addr];

    end

    // Video output: read only
    always @(posedge clk) begin
        scan_read_data <= pixels[scan_addr];
    end

endmodule