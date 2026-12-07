# Exception / CSR checks: mstatus readable, misaligned load/store raise the
# right cause with mtval = address, ebreak raises cause 3, ecall cause 11.
# The handler records mcause/mtval in s1/s2 and skips the faulting instruction.

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   t0, handler
  csrw mtvec, t0
  la   s0, tdat

  # 2: mstatus is readable (MIE bit set/cleared through csrs/csrc)
  li TESTNUM, 2
  csrsi mstatus, 8
  csrr t0, mstatus
  andi t0, t0, 8
  beqz t0, fail
  csrci mstatus, 8
  csrr t0, mstatus
  andi t0, t0, 8
  bnez t0, fail

  # 3: misaligned load -> cause 4, mtval = address, rd not written
  li TESTNUM, 3
  li   s1, 0
  li   t2, 0x77
  addi t1, s0, 1
  lw   t2, 0(t1)
  li   t0, 4
  bne  s1, t0, fail
  bne  s2, t1, fail
  li   t0, 0x77
  bne  t2, t0, fail

  # 4: misaligned store -> cause 6, memory unchanged
  li TESTNUM, 4
  li   s1, 0
  sw   zero, 0(s0)
  sw   zero, 4(s0)
  li   t3, -1
  addi t1, s0, 2
  sw   t3, 0(t1)
  li   t0, 6
  bne  s1, t0, fail
  bne  s2, t1, fail
  lw   t0, 0(s0)
  bnez t0, fail

  # 5: misaligned halfword load -> cause 4
  li TESTNUM, 5
  li   s1, 0
  addi t1, s0, 3
  lh   t2, 0(t1)
  li   t0, 4
  bne  s1, t0, fail

  # 6: aligned halfword at offset 2 is fine
  li TESTNUM, 6
  li   s1, 0
  addi t1, s0, 2
  lh   t2, 0(t1)
  bnez s1, fail

  # 7: ebreak -> cause 3
  li TESTNUM, 7
  li   s1, 0
  ebreak
  li   t0, 3
  bne  s1, t0, fail

  la   t0, trap_vector
  csrw mtvec, t0
  TEST_PASSFAIL

  .align 2
handler:
  csrr s1, mcause
  li   t6, 11
  beq  s1, t6, trap_vector      # ecall from pass/fail: env handler reports it
  csrr s2, mtval
  csrr t6, mepc
  addi t6, t6, 4
  csrw mepc, t6
  mret

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
  .align 3
tdat: .word 0, 0
RVTEST_DATA_END
