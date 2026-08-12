VERILATOR ?= verilator
ROOT := ../..
RTL := $(ROOT)/generated/rtl/harris_candidate_pkg.sv \
       $(ROOT)/generated/rtl/harris_candidate_fifo.sv \
       $(ROOT)/generated/rtl/harris_subpixel_core.sv \
       $(ROOT)/generated/rtl/harris_scan_core.sv \
       $(ROOT)/generated/rtl/harris_core.sv \
       $(ROOT)/generated/rtl/harris_accel_dma_shell.sv \
       $(ROOT)/generated/rtl/harris_accel_top.sv
WARN := -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL \
        -Wno-UNUSEDPARAM -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND

.PHONY: all lint test clean

all: test

lint:
	$(VERILATOR) --lint-only --assert --timing $(WARN) \
	  --top-module harris_accel_top $(RTL)

build/Vharris_accel_top: $(RTL) harris_accel_e2e_tb.cpp \
                         $(ROOT)/runtime/harris_verilated_backend.cpp \
                         $(ROOT)/src/harris_reference.cpp
	mkdir -p build
	$(VERILATOR) --cc --exe --build --assert --timing $(WARN) \
	  --top-module harris_accel_top --Mdir build \
	  -CFLAGS "-std=c++17 -O2 -I$(abspath $(ROOT)/include)" \
	  $(RTL) harris_accel_e2e_tb.cpp \
	  $(ROOT)/runtime/harris_verilated_backend.cpp \
	  $(ROOT)/src/harris_reference.cpp

test: lint build/Vharris_accel_top
	build/Vharris_accel_top

clean:
	rm -rf build
