fuzzer-build:
    verilator --binary --main --top-module runner src/cpu* fuzz/runner.sv -Mdir sim/
    
