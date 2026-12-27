# RISC-V from Scratch

Building a RISC-V CPU in Verilog from the ground up. Starting with the basics and adding pieces until there's a working processor.

# Stage 1
Creating a single cycle cpu, no pipelining

`regfile.sv`
32 registers that instructions read from and write to, can read from two resgist rs1 and rs2, this is purely combinational. Can write on register per clk, only when write enable is high and never writes to x0.

`alu.sv`
alu takes two 32 bit numbers and operation code then outputs the result, all combination 
| Op code | Name | Operation |
|---|---|---|
| 0 | ADD | a + b |
| 1 | SUB | a - b |
| 2 | AND | a & b |
| 3 | OR | a \| b |
| 4 | XOR | a ^ b |
| 5 | SLL | a << b[4:0] |
| 6 | SRL | a >> b[4:0] |
| 7 | SRA | a >>> b[4:0] |
| 8 | SLT | 1 if a < b (signed) |
| 9 | SLTU | 1 if a < b (unsigned) |

`decode.sv`
takes in 32 bit instr and then it figures out what each part of that instruction tells which register to read, which ALU operation to run, or whether to read or write in memory, and if there is an immediate value, creates the signals that the CPU should follow

| Type   | Opcode  | rd_we | alu_src | mem_read | mem_write | mem_to_reg | branch | jal | jalr |
|--------|---------|-------|---------|----------|-----------|------------|--------|-----|------|
| R      | 0110011 | 1     | 0       | 0        | 0         | 0          | 0      | 0   | 0    |
| I-arith| 0010011 | 1     | 1       | 0        | 0         | 0          | 0      | 0   | 0    |
| I-load | 0000011 | 1     | 1       | 1        | 0         | 1          | 0      | 0   | 0    |
| S      | 0100011 | 0     | 1       | 0        | 1         | 0          | 0      | 0   | 0    |
| B      | 1100011 | 0     | 0       | 0        | 0         | 0          | 1      | 0   | 0    |
| JAL    | 1101111 | 1     | 0       | 0        | 0         | 0          | 0      | 1   | 0    |
| JALR   | 1100111 | 1     | 1       | 0        | 0         | 0          | 0      | 0   | 1    |
| LUI    | 0110111 | 1     | 1       | 0        | 0         | 0          | 0      | 0   | 0    |
| AUIPC  | 0010111 | 1     | 1       | 0        | 0         | 0          | 0      | 0   | 0    |

`lsu.sv`
lsu does the reading and writing memory at the byte/halfword/word level, store takes the values and figures out where to write by setting be, and then concatenates it correctly in mem_wdata. load takes in raw 32-bit word form memory taking the byte halfword or word based on the input, the lower bits of addr, 0 and 1 determine if it is a byte or hlafword if that is what is being used.

`rv32i_top.sv`
wires all four modules together into a complete CPU. Holds the PC register, instruction memory, and data memory. On every clock cycle it fetches an instruction, decodes it, reads registers, runs the ALU, accesses memory if needed, writes the result back, and updates the PC.

Summary 
A single-cycle RV32I CPU, every instruction completes in one clock cycle. An instruction comes in, decode figures out what to do, the ALU computes the result, the LSU handles any memory access, and the result gets written back to the register file. The PC then moves to the next instruction, a branch target, or a jump target.

# Stage 2
Converting the single-cycle CPU into a 5-stage pipeline: IF → ID → EX → MEM → WB. Instead of one instruction per cycle taking the full path, multiple instructions run simultaneously — each in a different stage.

Pipeline registers sit between each stage and hold the outputs so the next stage can read them on the following cycle without getting clobbered by the next instruction coming in behind it.

`rv32i_core.sv` (rewritten, split out of `rv32i_top.sv` later)
The core defines four pipeline register structs (`if_id_t`, `id_ex_t`, `ex_mem_t`, `mem_wb_t`) and implements all five stages. Each stage reads from the register behind it, does its work, and writes into the register in front of it on the rising clock edge.

**Forwarding**
Without forwarding, an instruction that writes a register can't be read by the next instruction until writeback completes three cycles later. Forwarding detects when EX needs a value that's already computed but not yet written back, and routes it directly:
- EX/MEM forward — result from one instruction ago fed directly into EX inputs
- MEM/WB forward — result from two instructions ago fed into EX inputs

`forwardA` and `forwardB` are 2-bit mux selects: `00` = use register file value, `10` = forward from EX/MEM, `01` = forward from MEM/WB.

**Load-use stall**
Forwarding can't fix a load followed immediately by a dependent instruction — the load result doesn't exist until after the MEM stage, which is the same cycle as the next instruction's EX. One stall cycle is inserted: the PC and IF/ID register freeze, and a bubble (all-zero control signals) is injected into ID/EX. The load result is then available via MEM/WB forwarding one cycle later.

**Branch flush**
Branches, JAL, JALR (and fence.i) are resolved in EX, using the forwarded operands. By then two wrong instructions have entered the pipeline behind the branch. When a branch is taken, both IF/ID and ID/EX are zeroed out (flushed) on the next cycle, discarding the wrong instructions. A redirect always wins over a load-use stall.

**Register file bypass**
If WB writes a register in the same cycle ID reads it, the register file returns the new value (write-through), so no forwarding path is needed from WB into ID.

Summary
A 5-stage pipelined RV32I CPU with full hazard handling. Back-to-back dependent instructions work without any NOPs thanks to forwarding. Load-use hazards are handled with a one-cycle stall. Taken branches flush two pipeline stages and redirect the PC to the correct target.

# Stage 3
Adding M-mode privileged hardware: CSR registers, trap handling, and timer interrupts. This is what lets the CPU run an operating system — without it there's no way to handle syscalls, recover from faults, or schedule processes.

`csr.sv`
A new module holding all privileged state. Implements two ports: a combinational read port (any instruction can read a CSR in EX) and a clocked write port. On a trap it atomically saves mepc/mcause/mtval and clears MIE. On mret it restores MIE from MPIE.

| CSR | Address | Purpose |
|---|---|---|
| mstatus | 0x300 | Global interrupt enable (MIE bit 3, MPIE bit 7), MPP always reads M |
| mie | 0x304 | Per-source interrupt enable (bit 7 = timer) |
| mtvec | 0x305 | Trap handler base address |
| mscratch | 0x340 | Scratch register for trap handlers |
| mepc | 0x341 | PC saved on trap, restored by mret, always a multiple of 4 |
| mcause | 0x342 | Why the trap happened (bit 31 = interrupt) |
| mtval | 0x343 | Extra info (bad address or illegal instruction word) |
| mip | 0x344 | Pending interrupts (bit 7 = MTIP) |
| misa | 0x301 | RV32I |
| mhartid | 0xF14 | Hardware thread ID, always 0 |
| mvendorid, marchid, mimpid, mconfigptr | 0xF11-0xF13, 0xF15 | Required by the spec, always 0 |
| mstatush, mhpmcounter3-31, mhpmevent3-31 | 0x310, 0xB03+, 0xB83+, 0x323+ | Required by the spec, always 0 |
| hpmcounter3-31, tselect, tdata1, tdata2 | 0xC03+, 0xC83+, 0x7A0-0x7A2 | Optional, always 0 (no event counters, no debug triggers) |
| cycle / mcycle | 0xC00, 0xB00 (+0xC80/0xB80 high) | Cycles since reset |
| time | 0xC01/0xC81 | 64-bit mtime, auto-increments every cycle |
| instret / minstret | 0xC02, 0xB02 (+0xC82/0xB82 high) | Instructions retired, counted as they leave EX |
| mtimecmp | 0x321/0x322 | Timer compare value (custom CSR, not bus-mapped yet), interrupt when mtime >= mtimecmp |

mcycle and minstret can be written, their read-only copies cycle and instret cannot. Any other CSR address, and any write to a read-only CSR, is an illegal instruction.

0x321/0x322 are not free addresses: the Smcntrpmf extension uses them for mcyclecfg and minstretcfg. This core does not have that extension, but the range for custom machine-mode CSRs is 0x7C0-0x7FF.

`decode.sv` (updated)
Added SYSTEM opcode (0x73) decoding. Recognises csrrw/csrrs/csrrc and their immediate variants, ecall, mret, and illegal instructions. Every encoding that RV32I, Zicsr and Zifencei do not define sets is_illegal, including the all-zero word and compressed instructions. Bubbles are all zero as well, but their valid bit is 0, so they never trap.

`rv32i_core.sv` (updated)
Trap sources wired into the pipeline, all taken in the EX stage:
- **ecall** — mcause=11
- **ebreak** — mcause=3, mtval=pc
- **Illegal instruction** — mcause=2, mtval=bad instruction word
- **Misaligned jump or taken branch** — mcause=0, mtval=target, the link register is not written
- **Misaligned load / store** — mcause=4 / 6, mtval=address (detected in EX from the ALU address)
- **Timer interrupt** — fires when mtime >= mtimecmp and interrupts are enabled, mcause=0x80000007

All use the same flush mechanism as branch: IF/ID and ID/EX are zeroed, PC redirects to mtvec. The trapping (or interrupted) instruction is squashed so it never reaches MEM/WB; an interrupted instruction re-executes after mret. Interrupts are only taken on a valid instruction (never on a bubble), so mepc is always a real PC. mret flushes the two stages and redirects PC to mepc.

fence is a no-op (in-order, single memory port). fence.i redirects to pc+4 to refetch, and stores write both imem and dmem, so self-modifying code works.

**CSR instructions**
csrrw/csrrs/csrrc read the old CSR value into rd and write a new value. The result flows through EX/MEM → MEM/WB and writes back normally via the register file. The is_csr flag in the pipeline structs routes csr_rdata through the WB mux instead of alu_result.

Summary
An M-mode capable RV32I CPU. The processor can now take ecall traps (OS syscalls), detect and trap illegal instructions, handle timer interrupts, and return from trap handlers with mret. This is the minimum needed to run bare-metal firmware and eventually boot an OS.

# Core and simulation wrapper

`rv32i_core.sv` is the CPU: pipeline, register file and CSRs, with plain instruction and data memory ports. `rv32i_top.sv` is only for simulation. It connects the core to two memories that are loaded from a hex file.

| Port | Direction | Meaning |
|---|---|---|
| clk, reset | in | reset is synchronous, active high |
| imem_addr / imem_rdata | out / in | instruction fetch |
| dmem_addr, dmem_re, dmem_we | out | data address, load, store |
| dmem_be, dmem_wdata / dmem_rdata | out / in | byte enables and data, always a whole 32-bit word |
| retire | out | one instruction completed this cycle |

Read data has to come back in the same cycle as the address. Stores must also be visible to instruction fetch, or fence.i does nothing.

# Simulation & Testing

Run from `sim/`:
```bash
make riscv-tests      # official rv32ui-p-* ISA tests (riscv-software-src/riscv-tests)
make riscv-tests-mi   # official rv32mi-p-* machine-mode tests
make bench            # riscv-tests benchmarks, prints cycles / instret / CPI
make random           # 3000 random programs against a small reference model
make synth-check      # Yosys: latches, loops, double drivers in rv32i_core
make directed         # original hand-written tests (dmem[0] check)
../scripts/run_riscv_tests.sh directed   # directed hazard / trap regressions
```
All of these exit with an error if a test fails. Only `ma_data` is allowed to, so
`make riscv-tests-mi` does end with an error because of `pmpaddr` (see Results).
`scripts/get_riscv_tests.sh` clones riscv-tests into `third_party/` (done automatically on first run).
The testbench uses the standard `tohost` protocol: the program writes its result to `tohost`,
and printf from the benchmarks is handled by emulating the `SYS_write` syscall.
The core resets to `0x80000000` (the riscv-tests link address); memory is 512 KB in simulation.

## Results

**Official rv32ui-p ISA tests: 42/43 pass** (riscv-tests as of December 2026).
The one failure is `ma_data`, which requires hardware support for misaligned loads/stores.
This core raises the spec's misaligned-address exception instead (also legal), and the
bare `p` test environment has no handler to emulate the access, so that test cannot pass by design.

**Official rv32mi-p machine-mode tests: 15/16 pass.**
`pmpaddr` fails because it tests memory protection (PMP), which is optional and which this core
does not have. `breakpoint` passes only because it stops early when there are no debug triggers.

**Random programs: 3000/3000 match** (`scripts/random_check.py`): hazards, loops, CSR accesses,
traps and timer interrupts, compared with a small Python model. The model was written along with
the fixes in the second bug table and is not Spike, so a shared misreading of the spec is possible.

**Synthesis check**: `rv32i_core` goes through Yosys without warnings: 1,983 flip-flops
(992 of them the register file) and about 9,700 generic gates. No chip library or timing yet.

**Directed regressions** (`tests/directed/`): all 8 pass.
`timer_irq` sweeps a timer interrupt across every cycle of a body containing load-use
stalls and taken branches, and checks the interrupted code still computes the exact result.

**CPI on the riscv-tests benchmarks** (measured region, mcycle / minstret, `-O2 -march=rv32i`):

| Benchmark | Cycles | Instructions | CPI |
|---|---|---|---|
| dhrystone | 281,521 | 216,524 | 1.300 |
| median | 5,942 | 4,256 | 1.396 |
| multiply | 33,613 | 26,817 | 1.253 |
| qsort | 172,479 | 123,214 | 1.400 |
| rsort | 182,388 | 171,135 | 1.066 |
| towers | 3,883 | 3,423 | 1.134 |
| vvadd | 3,013 | 2,417 | 1.247 |
| **All** | 682,839 | 547,786 | **1.247** |

The CPI above 1 comes from the 2-cycle taken-branch / jump penalty (no branch prediction)
and the 1-cycle load-use stall.

## Bugs found by bringing up riscv-tests

The original pipeline passed its own hand-written tests but **0/42** official tests.
Each bug below except 3 has a directed regression test that fails if the bug is reintroduced.
With bug 3 back in all six comparisons, every official and directed test reports a pass, `ma_data`
included: the shared riscv-tests startup code checks the register width with a `bltz`, which reads
an old value and takes the exit for the wrong width, and that exit counts as a pass. No test body
runs. `make random` does catch it (19 of the first 300 programs match).

| # | Bug | Symptom | Fix |
|---|---|---|---|
| 1 | LUI/AUIPC did not select the immediate as ALU operand B | `lui`/`la` produced `0+rs2` / `pc+rs2`; every test's setup code broke | set `alu_src` for LUI/AUIPC |
| 2 | No register-file write-through | a value read exactly 3 instructions after it was written was stale | bypass `rd_data` when WB writes the register ID reads |
| 3 | Branch compared un-forwarded register values | `addi x1,5; addi x2,3; beq x1,x2` was taken (compared 0 == 0) | compare `ex_rs1_fwd` / `ex_rs2_fwd` |
| 4 | JAL/JALR link register got the jump target | `jal ra, f` wrote the target, so returns went to the wrong place | carry real `pc+4` through MEM/WB |
| 5 | Branches resolved in MEM but only 2 stages flushed | the instruction right after a taken branch (e.g. a store) committed | resolve branches/jumps in EX |
| 6 | `fence` decoded as an illegal instruction | every test trapped at its final `fence` | decode MISC-MEM; fence = no-op, fence.i = refetch |
| 7 | SRA/SRAI shifted in zeros | `>>>` on an unsigned vector is a logical shift | `$signed(a) >>> shamt` |
| 8 | EX/MEM forwarding sent the ALU result for CSR reads | `csrr t1, x; addi t2, t1, 0` got garbage | forward the value the instruction will write back |
| 9 | Load-use stall froze the PC during a redirect | the redirect could be lost | redirect/trap overrides the stall |
| 10 | Timer interrupt let the interrupted instruction commit, and could fire on a bubble | instruction ran twice after mret; or mepc = 0 | squash the trapping instruction; only interrupt valid instructions |
| 11 | `mstatus` not readable; misaligned accesses silently wrong; ebreak ignored | | read port for mstatus/misa; cause 4/6/3 exceptions |

## Bugs found by reading the RTL against the spec

The pipeline itself was right: 600 random programs without traps ran correctly before any of these
fixes. The bugs were in what happens with instructions and CSRs the core does not support.
Each one except the script (20) has a directed test that failed before the fix.

| # | Bug | Symptom | Fix | Test |
|---|---|---|---|---|
| 12 | Encodings outside RV32I were not checked | `mul` ran as `add`, `ld` loaded 0, `sd` stored a word, a word of zeros was a NOP, `sret` did nothing | decode checks funct3, funct7 and the whole SYSTEM word | `illegal` |
| 13 | No trap on a jump to a misaligned address | the link register was written and fetch went on at the word below | cause 0, taken by the jump itself in EX | `jump_misaligned` |
| 14 | Writes to mcause and mtval were ignored | a handler could not restore them | write ports added | `csr_warl` |
| 15 | mepc, mtvec, mstatus, mie kept any value | software was told that S-mode, U-mode, floating point and vectored interrupts exist | only bits that work are stored | `csr_warl` |
| 16 | Writes to mcycle and minstret were ignored | counters could not be reset | writable, and a write replaces that cycle's count | `counters` |
| 17 | minstret counted in WB but read in EX | up to 2 instructions missing, depending on how full the pipeline was | count when the instruction leaves EX | `counters` |
| 18 | `csrr` (CSRRS with x0) counted as a write | harmless until 16, then every counter read lost one count | no write when rs1 is x0 or the immediate is 0 | `counters` |
| 19 | Any CSR address was accepted, read-only ones could be "written" | reading `satp` gave 0 instead of a trap | illegal instruction | `csr_access` |
| 20 | The test script always returned success | a broken core looked like a clean run | exit code counts failures | |

**Cycle-by-cycle trace**
Add `ARGS="+TRACE"` to any run to print one line per clock cycle showing every pipeline stage:
```bash
make run TEST=hello EXPECTED=8 ARGS="+TRACE"
```

Output format:
```
[cycle] IF=<PC> | ID=<PC>:<instr> | EX=<PC> | MEM=addr=<addr> rw=<read><write> | WB=x<rd>=<val> we=<1/0> | STALL/FLUSH
```

Each column is one pipeline stage. You can watch instructions flow left to right across stages each cycle, see stall bubbles freeze the front of the pipeline, and see FLUSH discard wrong instructions after a branch or trap.
## Status / not done yet

Verified in Verilator simulation, plus a generic Yosys synthesis check of `rv32i_core`. Not yet built:
- **ASIC layout**: not run. The core needs a decision on memory first (see the port table above).
- **FPGA**: no Vivado synthesis or timing run yet (target board: Arty A7-100T). The core
  expects memory reads in the same cycle, so it has to be adapted to synchronous BRAM first.
- **UART MMIO** (16550-compatible at `0x1000_0000`): next stage.
- **Sv32 virtual memory, S-mode, PLIC, xv6**: planned after UART.
