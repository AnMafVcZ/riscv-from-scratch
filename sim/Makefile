RTL = ../rtl/core
TB  = ../tb/core

TEST     ?= hello
EXPECTED ?= 8
ARGS     ?=
# sim memory: 512 KB per array (benchmarks need ~128 KB of stack above _end)
MEM_WORDS ?= 131072

verilate:
	verilator --cc --exe --build -Wall \
		-Wno-EOFNEWLINE -Wno-UNUSEDSIGNAL -Wno-UNDRIVEN --public \
		$(RTL)/rv32i_top.sv \
		$(RTL)/rv32i_core.sv \
		$(RTL)/regfile.sv \
		$(RTL)/alu.sv \
		$(RTL)/decode.sv \
		$(RTL)/lsu.sv \
		$(RTL)/csr.sv \
		$(TB)/tb_core.cpp \
		--top-module rv32i_top \
		-GMEM_WORDS=$(MEM_WORDS) \
		-o sim_rv32i

run: verilate
	./obj_dir/sim_rv32i +HEX=../tests/$(TEST)_word.hex +EXPECTED=$(EXPECTED) $(ARGS)

# old directed tests (dmem[0] check)
directed: verilate
	@bad=0; for t in hello nop_test load_use_test branch_test; do \
		printf '%-14s ' $$t; ./obj_dir/sim_rv32i +HEX=../tests/$${t}_word.hex +EXPECTED=8 || bad=1; \
	done; exit $$bad

# official riscv-tests (rv32ui-p-*, rv32mi-p-*) and benchmarks
riscv-tests:
	../scripts/run_riscv_tests.sh
riscv-tests-mi:
	../scripts/run_riscv_tests.sh mi
bench:
	../scripts/run_riscv_tests.sh bench

# 3000 random programs, compared with a small reference model
random: verilate
	../scripts/random_check.py

# can rv32i_core become hardware? (Yosys: latches, loops, multiple drivers)
synth-check:
	@mkdir -p obj_dir
	@yosys -q -e '.*' -l obj_dir/synth_check.log -s ../scripts/synth_check.ys \
		&& sed -n '/=== rv32i_core ===/,$$p' obj_dir/synth_check.log

.PHONY: verilate run directed riscv-tests riscv-tests-mi bench random synth-check clean

clean:
	rm -rf obj_dir
