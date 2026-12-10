
module gfx_engine (
    input wire clk,
    input wire rst,

    // CPU interface
    input wire start,
    input wire [2:0] cmd,
    input wire [7:0] x,
    input wire [7:0] y,
    input wire [3:0] n,
    input wire [15:0] i_addr,
    input wire hires,
    input wire [1:0] plane,

    output reg busy,
    output reg collision,

    // Main memory interface
    output reg [15:0] mem_addr,
    input wire [7:0] mem_read_data,

    // Framebuffer interface
    output reg [12:0] fb_addr,
    output reg [1:0] fb_write_en,
    output reg [1:0] fb_write_data,
    input wire [1:0] fb_read_data
);
    // Command definitions 
    localparam CMD_CLEAR        = 3'd0;
    localparam CMD_DRAW         = 3'd1;
    localparam CMD_SCROLL_DOWN  = 3'd2;
    localparam CMD_SCROLL_RIGHT = 3'd3;
    localparam CMD_SCROLL_LEFT  = 3'd4;
    localparam CMD_SCROLL_UP    = 3'd5;

    // FSM States 
    localparam IDLE         = 4'd0;
    localparam CLEAR        = 4'd1;
    localparam FETCH        = 4'd2;
    localparam MEM_WAIT     = 4'd3;
    localparam LOAD_BYTE    = 4'd4;
    localparam READ_PIXEL   = 4'd5;
    localparam FB_WAIT      = 4'd6;
    localparam WRITE_PIXEL  = 4'd7;
    localparam NEXT_PIXEL   = 4'd8;
    localparam SCROLL_READ  = 4'd9;
    localparam SCROLL_WAIT  = 4'd10;
    localparam SCROLL_WRITE = 4'd11;
    localparam SCROLL_NEXT  = 4'd12;
    localparam FINISH       = 4'd13;

    reg [3:0] state;

    // The CPU runs on the slower tick_fsm clock, so `start` stays high for a whole
    // tick_fsm period (~100 clk cycles). React only to its rising edge, otherwise a
    // short command finishes, sees start still high, and runs again (a sprite drawn
    // twice XORs itself away).
    reg start_prev;
    wire start_rise = start & ~start_prev;
    always @(posedge clk) begin
        if (rst) start_prev <= 1'b0;
        else     start_prev <= start;
    end

    // Internal Registers 
    // Saved CPU inputs
    reg [2:0] saved_cmd;
    reg [7:0] saved_x;
    reg [7:0] saved_y;
    reg [3:0] saved_n;
    reg saved_hires;
    reg [1:0] saved_plane;

    // Sprite drawing
    reg [15:0] sprite_ptr;
    reg [7:0] sprite_byte;

    reg [4:0] row_count;
    reg [4:0] col_count;
    reg [4:0] sprite_width;
    reg [4:0] sprite_height;

    reg current_plane;
    reg [1:0] subpixel;

    // Clear and scroll counters
    reg [12:0] clear_count = 13'd0;
    reg [12:0] scroll_count;

    // Coordinate convertions and calculations 
    wire [7:0] logical_x;
    wire [7:0] logical_y;

    assign logical_x = saved_x + col_count;
    assign logical_y = saved_y + row_count;

    wire [6:0] physical_x;
    wire [5:0] physical_y;

    // High resolution: one physical pixel
    // Low resolution: four physical pixels

    assign physical_x = saved_hires ?
                        logical_x[6:0] :
                        {logical_x[5:0], subpixel[0]};

    assign physical_y = saved_hires ?
                        logical_y[5:0] :
                        {logical_y[4:0], subpixel[1]};

    wire sprite_bit;

    assign sprite_bit =
        sprite_byte[7 - col_count[2:0]];

    // Scroll coordinate calculations

    integer dest_x;
    integer dest_y;
    integer source_x;
    integer source_y;
    integer scroll_amount;

    reg source_valid;

    always @(*) begin

        dest_x = scroll_count[6:0];
        dest_y = scroll_count[12:7];

        source_x = dest_x;
        source_y = dest_y;

        scroll_amount = saved_n;

        // Low-resolution pixels are 2x2
        if (!saved_hires)
            scroll_amount = scroll_amount * 2;

        case (saved_cmd)

            CMD_SCROLL_DOWN:
                source_y = dest_y - scroll_amount;

            CMD_SCROLL_UP:
                source_y = dest_y + scroll_amount;

            CMD_SCROLL_RIGHT:
                source_x = dest_x -
                           (saved_hires ? 4 : 8);

            CMD_SCROLL_LEFT:
                source_x = dest_x +
                           (saved_hires ? 4 : 8);

            default: begin
                source_x = dest_x;
                source_y = dest_y;
            end

        endcase

        source_valid =
            (source_x >= 0) &&
            (source_x < 128) &&
            (source_y >= 0) &&
            (source_y < 64);

    end

    // Main State Machine 

    always @(posedge clk) begin

        if (rst) begin

            state <= IDLE;

            busy <= 1'b0;
            collision <= 1'b0;

            mem_addr <= 16'd0;
            fb_addr <= clear_count;
            fb_write_en <= 2'b11;
            fb_write_data <= 2'b00;
            clear_count <= clear_count + 1;

            saved_cmd <= 0;
            saved_x <= 0;
            saved_y <= 0;
            saved_n <= 0;
            saved_hires <= 0;
            saved_plane <= 0;

            sprite_ptr <= 0;
            sprite_byte <= 0;
            row_count <= 0;
            col_count <= 0;
            sprite_width <= 0;
            sprite_height <= 0;

            current_plane <= 0;
            subpixel <= 0;

            scroll_count <= 0;

        end

        else begin

            // Default: no framebuffer write
            fb_write_en <= 2'b00;

            case (state)
    
                // IDLE: Receiving CPU commnad 

                IDLE: begin

                    busy <= 1'b0;

                    if (start_rise) begin

                        busy <= 1'b1;
                        collision <= 1'b0;

                        // Save CPU inputs
                        saved_cmd <= cmd;
                        saved_x <= x;
                        saved_y <= y;
                        saved_n <= n;
                        saved_hires <= hires;
                        saved_plane <= plane;

                        // No selected planes
                        if (plane == 2'b00) begin
                            state <= FINISH;
                        end

                        // Clear screen
                        else if (cmd == CMD_CLEAR) begin

                            clear_count <= 0;
                            state <= CLEAR;

                        end

                        // Draw sprite
                        else if (cmd == CMD_DRAW) begin

                            sprite_ptr <= i_addr;

                            row_count <= 0;
                            col_count <= 0;
                            subpixel <= 0;

                            if (n == 0) begin
                                sprite_width <= 16;
                                sprite_height <= 16;
                            end

                            else begin
                                sprite_width <= 8;
                                sprite_height <= n;
                            end

                            // Start with plane 1 if it is selected 
                        
                            if (plane[0])
                                current_plane <= 0;
                            else
                                current_plane <= 1;

                            state <= FETCH;

                        end

                        // Scroll screen controls 
                        else if (
                            cmd == CMD_SCROLL_DOWN ||
                            cmd == CMD_SCROLL_RIGHT ||
                            cmd == CMD_SCROLL_LEFT ||
                            cmd == CMD_SCROLL_UP
                        ) begin

                            // Down/right: move backward
                            if (cmd == CMD_SCROLL_DOWN ||
                                cmd == CMD_SCROLL_RIGHT)
                                scroll_count <= 8191;

                            // Up/left: move forward
                            else
                                scroll_count <= 0;

                            state <= SCROLL_READ;

                        end

                        else begin
                            state <= FINISH;
                        end

                    end
                end

                // Clear Implementation 
            
                CLEAR: begin

                    fb_addr <= clear_count;
                    fb_write_data <= 2'b00;
                    fb_write_en <= saved_plane;

                    if (clear_count == 8191)
                        state <= FINISH;

                    else
                        clear_count <= clear_count + 1'b1;

                end

                // Draw Implemenation 

                // Request sprite byte
                FETCH: begin

                    mem_addr <= sprite_ptr;
                    state <= MEM_WAIT;

                end

                // Wait for synchronous RAM
                MEM_WAIT: begin

                    state <= LOAD_BYTE;

                end

                // Save the returned byte
                LOAD_BYTE: begin

                    sprite_byte <= mem_read_data;

                    sprite_ptr <= sprite_ptr + 1'b1;

                    state <= READ_PIXEL;

                end

                // Calculate framebuffer address
                READ_PIXEL: begin

                    if (sprite_bit == 1'b0) begin

                        // Transparent sprite pixel
                        state <= NEXT_PIXEL;

                    end

                    else begin

                        fb_addr <= {
                            physical_y,
                            physical_x
                        };

                        state <= FB_WAIT;

                    end

                end

                // Wait for framebuffer read
                FB_WAIT: begin

                    state <= WRITE_PIXEL;

                end

                // XOR pixel and detect collision
                WRITE_PIXEL: begin

                    if (fb_read_data[current_plane])
                        collision <= 1'b1;

                    fb_write_data <= ~fb_read_data;

                    if (current_plane == 0)
                        fb_write_en <= 2'b01;
                    else
                        fb_write_en <= 2'b10;

                    state <= NEXT_PIXEL;

                end

                // Advance to next sprite pixel
                NEXT_PIXEL: begin

                    // Low resolution: finish all four pixels of the 2x2 block

                    if (!saved_hires &&
                        sprite_bit &&
                        subpixel != 3) begin

                        subpixel <= subpixel + 1'b1;
                        state <= READ_PIXEL;

                    end

                    else begin

                        subpixel <= 0;

                        // End of sprite row
                        if (col_count ==
                            sprite_width - 1'b1) begin

                            col_count <= 0;

                            // End of sprite
                            if (row_count ==
                                sprite_height - 1'b1) begin

                                row_count <= 0;

                                // Draw second plane
                                // if both are selected

                                if (current_plane == 0 &&
                                    saved_plane[1]) begin

                                    current_plane <= 1;
                                    state <= FETCH;

                                end

                                else begin
                                    state <= FINISH;
                                end

                            end

                            // Next sprite row
                            else begin

                                row_count <= row_count + 1'b1;
                                state <= FETCH;

                            end

                        end

                        // Continue current row
                        else begin

                            col_count <= col_count + 1'b1;

                            // Fetch second byte of a 16-pixel-wide row
                            

                            if (col_count[2:0] == 3'd7)
                                state <= FETCH;

                            else
                                state <= READ_PIXEL;

                        end

                    end

                end

                // Scroll Implementation 

                // Read source pixel
                SCROLL_READ: begin

                    if (source_valid) begin

                        fb_addr <= {
                            source_y[5:0],
                            source_x[6:0]
                        };

                        state <= SCROLL_WAIT;

                    end

                    else begin

                        // New area must be cleared
                
                        fb_addr <= scroll_count;
                        fb_write_data <= 2'b00;
                        fb_write_en <= saved_plane;

                        state <= SCROLL_NEXT;

                    end

                end

                // Wait for framebuffer read
                SCROLL_WAIT: begin

                    state <= SCROLL_WRITE;

                end

                // Copy source to destination
                SCROLL_WRITE: begin

                    fb_addr <= scroll_count;
                    fb_write_data <= fb_read_data;
                    fb_write_en <= saved_plane;

                    state <= SCROLL_NEXT;

                end

                // Advance scroll counter
                SCROLL_NEXT: begin

                    if (saved_cmd == CMD_SCROLL_DOWN ||
                        saved_cmd == CMD_SCROLL_RIGHT) begin

                        if (scroll_count == 0)
                            state <= FINISH;

                        else begin

                            scroll_count <= scroll_count - 1'b1;
                            state <= SCROLL_READ;

                        end

                    end

                    else begin

                        if (scroll_count == 8191)
                            state <= FINISH;

                        else begin

                            scroll_count <= scroll_count + 1'b1;
                            state <= SCROLL_READ;

                        end

                    end

                end

                // Finish Command 

                FINISH: begin

                    busy <= 1'b0;
                    state <= IDLE;

                end

                default: begin

                    busy <= 1'b0;
                    state <= IDLE;

                end

            endcase

        end

    end

endmodule

// This is where I used the most AI because 
// I didn't know where to start. I first asked AI 
// to write me a general outline of everything my 
// engine should need. With that outline I tried my 
// best to fill in what I can. I learned through the 
// outline that the engine takes the commands and puts 
// each through an FSM and was able to assign/make these. 
// I did learn through AI that the CPU operates slower than 
// the graphics engine, so I needed to detect the CPU's start signal. 
// Most of the operations were attempted to be coded but were corrected 
// with AI. I had the hardest time with the draw operation because it has 
// so many processes that it was hard to account for all of them. For draw, 
// I learned that I needed to start in IDLE, fetch the requisition sprite byte, 
// store the sprite date, read the existing framebuffer pixel, and detect collisions. 

