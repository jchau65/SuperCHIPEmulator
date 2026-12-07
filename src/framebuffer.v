module framebuffer (
    input wire clk,

    // Graphics engine port
    input wire [12:0] draw_addr,
    input wire [1:0] draw_write_en,
    input wire [1:0] draw_write_data,
    output reg [1:0] draw_read_data,

    // Video output port
    input wire [12:0] scan_addr,
    output reg [1:0] scan_read_data
);

    // 128 x 64 pixels, two color planes
    reg [1:0] pixels [0:8191];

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