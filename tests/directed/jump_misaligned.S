# Jumps to an address that is not a multiple of 4. Without the C extension the
# taken branch or jump itself must trap: cause 0, mtval = target, mepc = the
# PC of the jump, and the link register is not written.
# The handler records mcause/mtval/mepc in s1/s2/s3 and skips the jump.
# JAL and branch are raw words because the assembler refuses odd targets.

#include "riscv_test.h"
#include "test_macros.h"

# The jump is at 1:, its target is 1: + 10. t0 is the link register.
#define MISALIGNED(num, insn...) \
  li TESTNUM, num;              \
  li s1, 99;                    \
  li t0, 0x77;                  \
  la t1, 1f;                    \
1:insn;                         \
  nop;                          \
  nop;                          \
  nop;                          \
  bnez s1, fail;                \
  bne s3, t1, fail;             \
  addi t1, t1, 10;              \
  bne s2, t1, fail;             \
  li t1, 0x77;                  \
  bne t0, t1, fail

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   t0, handler
  csrw mtvec, t0

  MISALIGNED(2, .word 0x00a002ef)       # jal  t0, 1b + 10
  MISALIGNED(3, .word 0x00000563)       # beq  x0, x0, 1b + 10
  MISALIGNED(4, jalr t0, 10(t1))
  MISALIGNED(5, jalr t0, 11(t1))        # JALR clears bit 0, bit 1 still traps

  # 6: a branch that is not taken never traps
  li   TESTNUM, 6
  li   s1, 99
  .word 0x00001563                      # bne  x0, x0, . + 10
  li   t0, 99
  bne  s1, t0, fail

  # 7: JALR to an address with only bit 0 set is legal
  li   TESTNUM, 7
  la   t1, 1f
  jalr t0, 1(t1)
  j    fail
1:li   t1, 99
  bne  s1, t1, fail

  # 8: the trap must win over a load-use stall on the wrong path
  li   TESTNUM, 8
  la   s0, tdat
  li   t2, 5
  .word 0x00a002ef                      # jal  t0, . + 10
  j    1f
  lw   t2, 0(s0)
  addi t2, t2, 1
1:bnez s1, fail
  li   t0, 5
  bne  t2, t0, fail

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
tdat: .word 0
RVTEST_DATA_END
