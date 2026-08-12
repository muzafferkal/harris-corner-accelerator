VERILATOR ?= verilator
ROOT := ../..
RTL := $(ROOT)/generated/rtl/harris_candidate_pkg.sv \
       $(ROOT)/generated/rtl/harris_candidate_fifo.sv \
       $(ROOT)/generated/rtl/harris_subpixel_core.sv \
       $(ROOT)/generated/rtl/harris_scan_core.sv \
       $(ROOT)/generated/rtl/harris_core.sv
WARN := -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL \
        -Wno-UNUSEDPARAM -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND

.PHONY: all lint subpixel core test clean

all: test

lint:
	python3 $(ROOT)/tools/generate.py --check
	$(VERILATOR) --lint-only --assert --timing $(WARN) \
	  --top-module harris_core $(RTL)

subpixel:
	mkdir -p build/subpixel
	$(VERILATOR) --cc --exe --build --assert --timing $(WARN) \
	  --top-module harris_subpixel_test_top --Mdir build/subpixel \
	  $(ROOT)/generated/rtl/harris_candidate_pkg.sv \
	  $(ROOT)/generated/rtl/harris_subpixel_core.sv \
	  harris_subpixel_test_top.sv harris_subpixel_tb.cpp
	build/subpixel/Vharris_subpixel_test_top

core:
	mkdir -p build/core
	$(VERILATOR) --cc --exe --build --assert --timing $(WARN) \
	  --top-module harris_core --Mdir build/core \
	  -CFLAGS "-std=c++17 -I$(abspath $(ROOT)/include)" \
	  $(RTL) harris_core_tb.cpp $(ROOT)/src/harris_reference.cpp
	build/core/Vharris_core

test: lint subpixel core

clean:
	rm -rf build
