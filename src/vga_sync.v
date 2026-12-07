module vga_sync (
    input wire clk,
    input wire rst,
    input wire pix_en,

    output reg [9:0] hcount,
    output reg [9:0] vcount,

    output wire video_on,
    output wire hsync_n,
    output wire vsync_n
);

    always @(posedge clk) begin
        if (rst) begin
            hcount <= 10'd0;
            vcount <= 10'd0;
        end

        else if (pix_en) begin

            // End of horizontal line
            if (hcount == 10'd799) begin
                hcount <= 10'd0;

                // End of entire frame
                if (vcount == 10'd524)
                    vcount <= 10'd0;
                else
                    vcount <= vcount + 1'b1;
            end

            else begin
                hcount <= hcount + 1'b1;
            end

        end
    end

    // Visible screen region
    assign video_on =
        (hcount < 640) && (vcount < 480);

    // Active-low synchronization signals
    assign hsync_n =
        !((hcount >= 656) && (hcount < 752));

    assign vsync_n =
        !((vcount >= 490) && (vcount < 492));

endmodule