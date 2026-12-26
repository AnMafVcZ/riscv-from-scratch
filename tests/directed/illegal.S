# Illegal instruction checks. Every encoding that RV32I + Zicsr + Zifencei does
# not define must trap with cause 2, mtval = the instruction word, mepc = its
# own PC, and must not write a register or memory.
# The handler records mcause/mtval/mepc in s1/s2/s3 and skips the instruction.
# Cases are one line each, so one case can be tried on its own.

#include "riscv_test.h"
#include "test_macros.h"

# rd is t2 wherever the encoding has one: it must keep its old value (0x77).
#define ILLEGAL(num, insn...)   \
  li TESTNUM, num;              \
  li s1, 0;                     \
  li t2, 0x77;                  \
1:insn;                         \
  li t0, 2;                     \
  bne s1, t0, fail;             \
  la t0, 1b;                    \
  bne s3, t0, fail;             \
  lw t0, 0(t0);                 \
  bne s2, t0, fail;             \
  li t0, 0x77;                  \
  bne t2, t0, fail

#define LEGAL(num, insn...)     \
  li TESTNUM, num;              \
  li s1, 0;                     \
  insn;                         \
  bnez s1, fail

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   t0, handler
  csrw mtvec, t0
  la   s0, tdat
  li   t1, 3

  # R-type: funct7 must be 0000000, or 0100000 for SUB and SRA only
  ILLEGAL(2,  .insn r 0x33, 0, 0x01, t2, t1, t1)   # mul: ran as add
  ILLEGAL(3,  .insn r 0x33, 4, 0x01, t2, t1, t1)   # div: ran as xor
  ILLEGAL(4,  .insn r 0x33, 7, 0x20, t2, t1, t1)   # andn (Zbb): ran as and
  ILLEGAL(5,  .insn r 0x33, 0, 0x40, t2, t1, t1)   # bit 31 set: ran as add

  # shift immediates: same rule for the upper 7 bits
  ILLEGAL(6,  .insn r 0x13, 1, 0x01, t2, t1, x0)   # slli by 32
  ILLEGAL(7,  .insn r 0x13, 1, 0x20, t2, t1, x1)
  ILLEGAL(8,  .insn r 0x13, 5, 0x01, t2, t1, x1)
  ILLEGAL(9,  .insn r 0x13, 5, 0x30, t2, t1, x1)   # rori (Zbb): ran as srai

  # loads and stores with no RV32 meaning
  ILLEGAL(10, .insn i 0x03, 3, t2, 0(s0))          # ld: wrote 0 to rd
  ILLEGAL(11, .insn i 0x03, 6, t2, 0(s0))          # lwu
  ILLEGAL(12, .insn i 0x03, 7, t2, 0(s0))
  ILLEGAL(13, .insn s 0x23, 3, t1, 0(s0))          # sd: stored a full word
  ILLEGAL(14, .insn s 0x23, 4, t1, 0(s0))
  li TESTNUM, 15
  lw   t0, 0(s0)
  bnez t0, fail                                    # nothing was stored

  # branch funct3 010/011, JALR funct3 != 0. The JALR must not jump or link.
  ILLEGAL(16, .insn sb 0x63, 2, x0, x0, fail)
  ILLEGAL(17, .insn sb 0x63, 3, x0, x0, fail)
  la   t3, fail
  ILLEGAL(18, .insn i 0x67, 1, t2, 0(t3))

  # SYSTEM: funct3 = 100, and funct3 = 000 other than ecall/ebreak/mret/wfi
  ILLEGAL(19, .insn i 0x73, 4, t2, 0(x0))
  ILLEGAL(20, sret)
  ILLEGAL(21, sfence.vma)
  ILLEGAL(22, .word 0x7b200073)                    # dret
  ILLEGAL(23, .insn i 0x73, 0, t2, 0(x0))          # ecall with rd != 0
  ILLEGAL(24, .insn i 0x73, 0, t2, 0x302(x0))      # mret with rd != 0

  # no C extension: instr[1:0] != 11 is illegal. All zeros is illegal always.
  ILLEGAL(25, .word 0x00000000)
  ILLEGAL(26, .word 0x00010001)                    # two c.nop
  ILLEGAL(27, .word 0xfffffffe)
  ILLEGAL(28, .word 0xffffffff)

  # Legal neighbours must not trap. FENCE ignores its reserved fields.
  LEGAL(40, slli t2, t1, 31)
  LEGAL(41, srai t2, t1, 31)
  LEGAL(42, wfi)
  LEGAL(43, .insn i 0x0f, 0, t2, -1(t1))
  LEGAL(44, .word 0x0100000f)                      # pause
  LEGAL(45, .insn i 0x0f, 1, t2, 5(t1))            # fence.i, odd fields

  # An illegal word on the wrong path of a taken branch must not trap.
  li   TESTNUM, 46
  li   s1, 0
  beq  x0, x0, 1f
  .word 0
  .word 0
1:bnez s1, fail

  la   t0, trap_vector
  csrw mtvec, t0
  TEST_PASSFAIL

  .align 2
handler:
  csrr s1, mcause
  li   t6, 11
  beq  s1, t6, trap_vector      # ecall from pass/fail: env handler reports it
  csrr s2, mtval
  csrr s3, mepc
  addi t6, s3, 4
  csrw mepc, t6
  mret

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
  .align 3
tdat: .word 0, 0
RVTEST_DATA_END
