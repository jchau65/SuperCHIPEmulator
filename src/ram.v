// http://devernay.free.fr/hacks/chip8/C8TECH10.HTM#2.1

module RAM(
    //clocks and timing
    input wire clk, //syncs to clock
    input sys_rst_n, //copies game into memory when active-low reset released
    input [2:0] game_sel, //selects game using board switches. reads once when reset is released
    output reg load_done, //becomes 1 when game fully copied, CPU in reset until then
    //CPU interface
    input wire [15:0] cpu_addr, // 16-bit byte address -> mem_addr
    input wire [7:0] cpu_write_data, // 8-bit write data -> mem_write_data
    input wire cpu_write_en, // active-high write enable (we) -> mem_write_en
    output reg [7:0] cpu_read_data, //8-bit read data -> mem_read_data
    //graphics engine read-only
    input wire [15:0] gfx_addr, //read address from graphics engine
    output reg [7:0] gfx_read_data //read data sent to graphics engine
);

reg [7:0] mem [0:65535]; //access 65536 byte addresses
always @(posedge clk) begin
    if (!sys_rst_n) begin
       load_done <= 1'b0; //PLACEHOLDER - load_done turns to 0 if sys_rst_n is 1 (button released)
    end else begin
        load_done <=1'b1; //turns load_done to 1 when game finishes copying
        if (cpu_write_en) begin
            mem[cpu_addr] <= cpu_write_data; //writes cpu driven data into memory address
        end
    end
    cpu_read_data <= mem[cpu_addr]; //updates CPU 1 clock cycle after cpu_addr
    gfx_read_data <= mem[gfx_addr]; //updates graphics 1 clock cycle after gfx_addr
end
endmodule