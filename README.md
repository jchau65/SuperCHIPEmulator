# XO-CHIP Game Console Implementation

A complete implementation of the XO-CHIP 8-bit Fantasy Console for FPGAs (specifically, the Artix-7). Tested and working against [Octo](https://johnearnest.github.io/Octo/) using [xoc-fuzz](https://git.fawkes.io/mtnash/xoc-fuzz) and [Timendus's CHIP-8 Test Suite](https://github.com/Timendus/chip8-test-suite).

Made for EC311 2026 - Team: Working Green Line - Members: Rose, Jackie, Callie, Kai (Jiayi)

**Demo**: <https://www.youtube.com/watch?v=TODO>

![The FPGA running Skyward](doc/skyward.png)
The game [Skyward](https://beyondloom.com/octo/play.html?p=skyward) running on an FPGA with this project.

## Project Structure
- `src/`: Main Verilog/SystemVerilog sources
- `test/`: Verilog testbenches for most modules
- `fuzz/runner.v`: SystemVerilog harness for running the CPU with [xoc-fuzz](https://git.fawkes.io/mtnash/xoc-fuzz)
- `constraints/`: Constraints file for implementation on the Nexsys A7 FPGA platform
- `*.mem` files: Memories used by the verilog for various lookup tables / content
- `Justfile`, `flake*`, `*.tcl`: files for automated builds and tests

## Running the Console

Requires Xilinx Vivado and appropriate licenses to be installed

First, build the console using `vivado -mode batch -script project.tcl`. Then, ensure `hw_server` is running and the FPGA is connected and run `vivado -mode batch -script upload.tcl`

To load a game, format an SD card with FAT32 and a MBR partition table. Then place the game in the root directory with a `.ch8` file extension. The game can also be loaded from a .mem file by modifying `project.tcl` to include it, although this disables RAM clear on reset since it would wipe the game.

### Inputs and Debug Display (Artix-7 only)

The two 7-segment displays will show the program counter and current opcode in 16-bit hex format. The rightmost three switches are used to select one of 8 roms on the SD card. The next 2 switches to the left are the color palette, and the 2 to the left of that are the emulator speed (20, 30, 200, or 1000 instructions per frame). After changing the game, remember to always reset the processor using the `CPU_RESET` button!

Audio features are also implemented and can be utilized via the mono audio jack on the Artix-7 (WIP).

### Code Layout

The following is the overall hierarchy of the source files:

- `src/console_top.v` - ties everything together (only for the Artix-7)
  - `src/clk_gen.v` - generates synchronized clock signals for other modules
  - `src/cpu.sv` - main processor code
    - `src/cpu_alu.v`
    - `src/cpu_bcd.sv` - BCD encoder
    - `src/cpu_font.v` - font sprite lookup function
  - `src/ram.v` - memory for the CPU
  - `src/gfx_engine.v` - graphics processor
    - `src/framebuffer.v`
    - `src/vga_sync.v`
    - `src/video_out.v`
  - `src/sd_bootloader.v` - loads levels from the SD card
    - `src/sd_controller.v`
    - `src/spi_master.v`
  - `src/audio.v`
  - `src/ps2_keypad.v`
  - `src/seg7_debug.v` - displays debugging information on the seven segment displays and other LEDs

 
