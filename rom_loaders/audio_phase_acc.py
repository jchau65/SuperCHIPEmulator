# this file generates a .mem file for precomputed values of inc for the 
# phase accumulator in audio.v, to be used as a LUT

# input variables
f_clk = 1e8 #clock freq
pitch_size = 256
bus_width = 32

# for loop to generate the .mem file
with open("audio_phase_acc.mem", "w") as f:
    # go through 0 to 255 for pitch
    for i in range(pitch_size):
        rate = 4000 * pow(2, ((i - 64) / 48)) # calculate rate for each pitch
        inc_str = "" # string --> holds the hexadecimal value of inc
        inc = round(rate * pow(2, bus_width) / f_clk) # calculated and rounded value of inc
        for j in range(bus_width//4 - 1, -1, -1):
            digit = 0 # stores value of digit

            # increments enough so that the digit is stored
            while inc >= pow(16, j):
                inc -= pow(16, j)
                digit += 1

            # gets the remainder so that the next digit is ready to be processed
            inc = inc % pow(16, j)

            # hex converter
            match digit:
                case 10:
                    inc_str += "A"
                case 11:
                    inc_str += "B"
                case 12:
                    inc_str += "C"
                case 13:
                    inc_str += "D"  
                case 14:
                    inc_str += "E"
                case 15:
                    inc_str += "F"
                case _:
                    inc_str += str(digit)
        f.write(inc_str + "\n") # write to .mem