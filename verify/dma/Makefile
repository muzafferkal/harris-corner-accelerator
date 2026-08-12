ROOT := ../..
RTL := $(ROOT)/generated/rtl/harris_accel_dma_shell.sv

.PHONY: test lint sim runtime-test clean

test: lint sim runtime-test

lint:
	python3 $(ROOT)/tools/generate.py --check
	verilator --lint-only --timing -Wall -Wno-fatal $(RTL)

sim:
	mkdir -p build
	verilator --binary --timing --assert -Wall -Wno-fatal \
	  --Mdir build --top-module harris_accel_dma_shell_tb \
	  $(RTL) harris_accel_dma_shell_tb.sv -o harris_dma_tb
	./build/harris_dma_tb

runtime-test:
	cc -std=c11 -Wall -Wextra -Werror -pedantic -I$(ROOT)/include \
	  $(ROOT)/runtime/harris_accel.c runtime_fake_mmio_test.c -o runtime_test
	./runtime_test
	c++ -std=c++17 -Wall -Wextra -Werror -pedantic -I$(ROOT)/include \
	  header_compile.cpp -o header_cpp_test
	./header_cpp_test
	cc -std=c11 -Wall -Wextra -Werror -pedantic -I$(ROOT)/include \
	  header_compile.c -o header_c_test
	./header_c_test

clean:
	rm -rf build runtime_test header_cpp_test header_c_test
