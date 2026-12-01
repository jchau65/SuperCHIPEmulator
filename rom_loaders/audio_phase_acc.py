# this file generates a .mem file for precomputed values of inc for the 
# phase accumulator in audio.v, to be used as a LUT

# input variables
powers_to_compute = 32
f_clk = 10e8
pitch_size = 256
bus_width = 32

# for loop to generate the .mem file
with open("audio_phase_acc.mem", "w") as f:
    for i in range(pitch_size):
        rate = 4000 * pow(2, (i - 64) / 48)
        print("rate=" + str(rate))
        inc_str = ""
        for j in range(bus_width//4 - 1, -1, -1):
            inc_str = inc_str + str(rate % pow(16, j))
            rate -= rate % pow(16, j)
            print(j)
        print("inc_str=" + inc_str)
