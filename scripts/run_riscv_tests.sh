#!/usr/bin/env bash
# Build the simulator + official rv32ui riscv-tests, run them all, print a summary.
#   scripts/run_riscv_tests.sh            official rv32ui ISA tests
#   scripts/run_riscv_tests.sh directed   directed hazard/trap regressions
#   scripts/run_riscv_tests.sh bench      benchmarks (prints CPI)
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-isa}"

[ -d "$ROOT/third_party/riscv-tests/isa" ] || "$ROOT/scripts/get_riscv_tests.sh"

make -s -C "$ROOT/sim" verilate >/dev/null || { echo "verilator build failed"; exit 2; }
SIM="$ROOT/sim/obj_dir/sim_rv32i"
B="$ROOT/tests/riscv-tests/build"

if [ "$MODE" = bench ]; then
    make -s -C "$ROOT/tests/riscv-tests" bench >/dev/null || exit 2
    files=("$B"/bench-*.elf); maxc=200000000
elif [ "$MODE" = directed ]; then
    make -s -C "$ROOT/tests/riscv-tests" >/dev/null || exit 2
    files=("$B"/directed-*.elf); maxc=200000
else
    make -s -C "$ROOT/tests/riscv-tests" >/dev/null || exit 2
    files=("$B"/rv32ui-p-*.elf); maxc=200000
fi

pass=0; total=0; failed=()
for elf in "${files[@]}"; do
    name=$(basename "$elf" .elf)
    tohost=$(riscv64-unknown-elf-nm "$elf" | awk '$3=="tohost"{print $1}')
    fromhost=$(riscv64-unknown-elf-nm "$elf" | awk '$3=="fromhost"{print $1}')
    "$SIM" +HEX="$B/$name.hex" +TOHOST="$tohost" +FROMHOST="$fromhost" \
           +MAXCYCLES=$maxc +NAME="$(echo "$name" | sed -E 's/^(rv32ui-p-|directed-|bench-)//')"
    if [ $? -eq 0 ]; then pass=$((pass+1)); else failed+=("$name"); fi
    total=$((total+1))
done
echo "----------------------------------------"
echo "$pass/$total passed"
[ ${#failed[@]} -gt 0 ] && echo "failed: ${failed[*]}"
exit 0
