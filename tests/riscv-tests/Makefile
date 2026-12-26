# Build the official riscv-tests (rv32ui-p-*, rv32mi-p-*) and benchmarks for this core.
#
#   make            build all ISA tests into build/
#   make bench      build the benchmarks (median, qsort, towers, ...)
#
# Source: https://github.com/riscv-software-src/riscv-tests
# Fetch it with ../../scripts/get_riscv_tests.sh (goes to third_party/riscv-tests).

RVT     ?= ../../third_party/riscv-tests
PREFIX  ?= riscv64-unknown-elf-
CC      := $(PREFIX)gcc
OBJCOPY := $(PREFIX)objcopy
BUILD   := build

ARCH    := -march=rv32i_zicsr_zifencei -mabi=ilp32

# ── ISA tests ─────────────────────────────────────────────────────
ISA_SUITES := rv32ui rv32mi
ISA_SRCS   := $(foreach s,$(ISA_SUITES),$(wildcard $(RVT)/isa/$(s)/*.S))
ISA_NAMES  := $(foreach s,$(ISA_SUITES),$(patsubst %.S,$(s)-p-%,$(notdir $(wildcard $(RVT)/isa/$(s)/*.S))))
ISA_HEX    := $(addprefix $(BUILD)/,$(addsuffix .hex,$(ISA_NAMES)))

ISA_CFLAGS := $(ARCH) -static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles \
              -I$(RVT)/env/p -I$(RVT)/isa/macros/scalar -T$(RVT)/env/p/link.ld

# directed regression tests (tests/directed/*.S), same env as the ISA tests
DIR_SRCS := $(wildcard ../directed/*.S)
DIR_HEX  := $(patsubst ../directed/%.S,$(BUILD)/directed-%.hex,$(DIR_SRCS))

all: $(ISA_HEX) $(DIR_HEX)

$(BUILD)/directed-%.elf: ../directed/%.S | $(BUILD)
	$(CC) $(ISA_CFLAGS) $< -o $@

$(BUILD)/rv32ui-p-%.elf: $(RVT)/isa/rv32ui/%.S | $(BUILD)
	$(CC) $(ISA_CFLAGS) $< -o $@

$(BUILD)/rv32mi-p-%.elf: $(RVT)/isa/rv32mi/%.S | $(BUILD)
	$(CC) $(ISA_CFLAGS) $< -o $@

# ── benchmarks ────────────────────────────────────────────────────
BENCHES := median qsort rsort towers vvadd multiply dhrystone
BENCH_HEX := $(addprefix $(BUILD)/bench-,$(addsuffix .hex,$(BENCHES)))
BENCH_CFLAGS := $(ARCH) -DPREALLOCATE=1 -mcmodel=medany -static -std=gnu99 -O2 \
                -ffast-math -fno-common -fno-builtin-printf -fno-tree-loop-distribute-patterns \
                -Wno-implicit-int -Wno-implicit-function-declaration \
                -I$(RVT)/benchmarks/common -I$(RVT)/env
BENCH_LDFLAGS := -nostdlib -nostartfiles -lm -lgcc -T $(RVT)/benchmarks/common/test.ld

bench: $(BENCH_HEX)

$(BUILD)/bench-%.elf: | $(BUILD)
	$(CC) $(BENCH_CFLAGS) -I$(RVT)/benchmarks/$* \
	    $(wildcard $(RVT)/benchmarks/$*/*.c) \
	    $(RVT)/benchmarks/common/syscalls.c $(RVT)/benchmarks/common/crt.S \
	    $(BENCH_LDFLAGS) -o $@

# ── ELF -> word hex (little-endian 32-bit words, image starts at lowest address)
$(BUILD)/%.hex: $(BUILD)/%.elf
	$(OBJCOPY) -O binary $< $(BUILD)/$*.bin
	python3 -c "import sys;d=open(sys.argv[1],'rb').read();d+=b'\0'*(-len(d)%4);\
	print('\n'.join('%08x'%int.from_bytes(d[i:i+4],'little') for i in range(0,len(d),4)))" \
	    $(BUILD)/$*.bin > $@

$(BUILD):
	mkdir -p $@

clean:
	rm -rf $(BUILD)

.PHONY: all bench clean
.SECONDARY:
