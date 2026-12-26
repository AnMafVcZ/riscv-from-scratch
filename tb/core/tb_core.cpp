// Verilator testbench for rv32i_top.
//
// Two modes:
//   legacy   (no +TOHOST): run a fixed number of cycles, check dmem[0] == +EXPECTED
//   tohost   (+TOHOST=<hex addr>): riscv-tests / benchmark protocol.
//            The program writes to `tohost` when done:
//              value odd  -> exit, code = value >> 1 (0 = PASS, else failing test number)
//              value even -> pointer to a syscall block (magic_mem); we emulate
//                            SYS_write so benchmark printf works, then set fromhost=1.
//
// Prints cycles, retired instructions and CPI for the whole run.
// +DUMP=<file> +DUMPAT=<hex>[,<hex>...] writes 512 memory words from each
// address to a file at the end (used by scripts/random_check.py).

#include "Vrv32i_top.h"
#include "Vrv32i_top_rv32i_top.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

static Vrv32i_top* top;
static uint32_t mem_words;

static const char* plusarg(int argc, char** argv, const char* name) {
    size_t n = strlen(name);
    for (int i = 1; i < argc; i++)
        if (argv[i][0] == '+' && strncmp(argv[i] + 1, name, n) == 0 && argv[i][n + 1] == '=')
            return argv[i] + n + 2;
    return nullptr;
}

// Direct access to the simulated data memory (dmem is /*verilator public*/).
static uint32_t& dmem_word(uint32_t addr) {
    return top->rv32i_top->dmem[(addr >> 2) & (mem_words - 1)];
}
static uint8_t dmem_byte(uint32_t addr) {
    return (dmem_word(addr) >> (8 * (addr & 3))) & 0xff;
}

static void tick() {
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vrv32i_top;
    mem_words = sizeof(top->rv32i_top->dmem) / sizeof(uint32_t);

    top->reset = 1;
    for (int i = 0; i < 10; i++) tick();
    top->reset = 0;

    const char* tohost_s = plusarg(argc, argv, "TOHOST");

    // ── legacy mode ─────────────────────────────────────────────
    if (!tohost_s) {
        const char* e = plusarg(argc, argv, "EXPECTED");
        int expected = e ? atoi(e) : 8;
        for (int i = 0; i < 10000; i++) tick();
        bool ok = (int)top->debug_dmem0 == expected;
        if (ok) printf("PASS: dmem[0] = %d\n", expected);
        else    printf("FAIL: dmem[0] = %d (expected %d)\n", top->debug_dmem0, expected);
        delete top;
        return ok ? 0 : 1;
    }

    // ── tohost mode ─────────────────────────────────────────────
    uint32_t tohost   = strtoul(tohost_s, nullptr, 16);
    const char* fh    = plusarg(argc, argv, "FROMHOST");
    uint32_t fromhost = fh ? strtoul(fh, nullptr, 16) : tohost + 0x40;
    const char* mc    = plusarg(argc, argv, "MAXCYCLES");
    uint64_t max_cycles = mc ? strtoull(mc, nullptr, 10) : 2000000;
    const char* name  = plusarg(argc, argv, "NAME");
    if (!name) name = "test";

    uint64_t cycles = 0, instret = 0;
    int exit_code = -1;

    while (cycles < max_cycles) {
        // sample the store about to commit on this edge
        top->clk = 0; top->eval();
        bool     st      = top->dbg_store;
        uint32_t st_addr = top->dbg_store_addr;
        uint32_t st_data = top->dbg_store_data;
        top->clk = 1; top->eval();
        cycles++;
        if (top->dbg_retire) instret++;   // mem_wb.valid after this edge

        if (st && (st_addr & ~3u) == (tohost & ~3u) && st_data != 0) {
            if (st_data & 1) { exit_code = st_data >> 1; break; }
            // syscall: magic_mem = uint64_t[8] = {which, arg0, arg1, arg2, ...}
            uint32_t mm    = st_data;
            uint32_t which = dmem_word(mm + 0);
            uint32_t a0    = dmem_word(mm + 8);
            uint32_t a1    = dmem_word(mm + 16);
            uint32_t a2    = dmem_word(mm + 24);
            if (which == 64) {            // SYS_write(fd, buf, len)
                for (uint32_t i = 0; i < a2; i++) putchar(dmem_byte(a1 + i));
                fflush(stdout);
                dmem_word(mm + 0) = a2;   // return value
                dmem_word(mm + 4) = 0;
            } else {
                fprintf(stderr, "[%s] unsupported syscall %u (a0=%u)\n", name, which, a0);
                dmem_word(mm + 0) = (uint32_t)-1;
            }
            dmem_word(fromhost) = 1;
            dmem_word(fromhost + 4) = 0;
        }
    }

    const char* dump = plusarg(argc, argv, "DUMP");
    const char* at   = plusarg(argc, argv, "DUMPAT");
    if (dump && at) {
        FILE* f = fopen(dump, "w");
        if (!f) { perror(dump); return 2; }
        for (char* p = const_cast<char*>(at); *p; p += (*p == ',')) {
            uint32_t base = strtoul(p, &p, 16);
            for (int i = 0; i < 512; i++) fprintf(f, "%08x\n", dmem_word(base + 4 * i));
        }
        fclose(f);
    }

    double cpi = instret ? (double)cycles / instret : 0.0;
    if (exit_code == 0)
        printf("PASS %-12s cycles=%-9llu instret=%-9llu CPI=%.3f\n", name,
               (unsigned long long)cycles, (unsigned long long)instret, cpi);
    else if (exit_code > 0)
        printf("FAIL %-12s failed test #%d  (cycles=%llu)\n", name, exit_code,
               (unsigned long long)cycles);
    else
        printf("FAIL %-12s TIMEOUT after %llu cycles\n", name, (unsigned long long)cycles);

    delete top;
    return exit_code == 0 ? 0 : 1;
}
