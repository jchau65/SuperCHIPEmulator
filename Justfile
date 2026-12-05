fuzzer-build:
    verilator --binary --main --debug --top-module runner src/cpu* fuzz/runner.v -Mdir sim/
    
