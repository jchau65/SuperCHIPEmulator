module video_out (
    input wire clk,
    input wire pix_en,

    input wire [9:0] hcount,
    input wire [9:0] vcount,
    input wire video_on,
    input wire hsync_n,
    input wire vsync_n,

    output wire [12:0] fb_addr,
    input wire [1:0] fb_pixel,
    input wire [1:0] palette_sel,

    output wire [3:0] vga_r,
    output wire [3:0] vga_g,
    output wire [3:0] vga_b,
    output reg vga_hs,
    output reg vga_vs
);

    wire game_area;

    assign game_area = video_on &&
                       (vcount >= 80) &&
                       (vcount < 400);

    // Convert monitor coordinates to
    // framebuffer coordinates
    wire [6:0] pixel_x;
    wire [5:0] pixel_y;

    assign pixel_x = hcount / 5;
    assign pixel_y = (vcount - 80) / 5;

    assign fb_addr = game_area ?
                     {pixel_y, pixel_x} : 13'd0;

    // Delay control signals to match
    // synchronous framebuffer reads
    reg game_area_d;

    always @(posedge clk) begin
        game_area_d <= game_area;
        vga_hs <= hsync_n;
        vga_vs <= vsync_n;
    end

    reg [11:0] rgb;

    always @(*) begin
        rgb = 12'h000;

        if (game_area_d) begin
            case (palette_sel)

                2'b00: begin
                    case (fb_pixel)
                        2'b00: rgb = 12'h000;
                        2'b01: rgb = 12'h777;
                        2'b10: rgb = 12'hBBB;
                        2'b11: rgb = 12'hFFF;
                    endcase
                end

                2'b01: begin
                    case (fb_pixel)
                        2'b00: rgb = 12'h000;
                        2'b01: rgb = 12'h050;
                        2'b10: rgb = 12'h0A0;
                        2'b11: rgb = 12'h0F0;
                    endcase
                end

                2'b10: begin
                    case (fb_pixel)
                        2'b00: rgb = 12'h000;
                        2'b01: rgb = 12'h850;
                        2'b10: rgb = 12'hC80;
                        2'b11: rgb = 12'hFC0;
                    endcase
                end

                2'b11: begin
                    case (fb_pixel)
                        2'b00: rgb = 12'hDDD;
                        2'b01: rgb = 12'h999;
                        2'b10: rgb = 12'h555;
                        2'b11: rgb = 12'h000;
                    endcase
                end

            endcase
        end
    end

    assign vga_r = rgb[11:8];
    assign vga_g = rgb[7:4];
    assign vga_b = rgb[3:0];

endmodule