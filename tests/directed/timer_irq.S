# Timer interrupt precision test.
#
# For every delay N in [0, MAX_N) the timer is armed to fire N cycles later,
# landing the interrupt at a different point of a body that mixes plain ALU ops,
# load-use stalls (bubbles) and taken branches (flushes). The body adds exactly
# EXPECT to s2 no matter where it is interrupted:
#   - if the interrupted instruction also commits, it runs twice after mret
#     and s2 comes out too large
#   - if the interrupt is taken on a bubble, mepc is garbage and we crash
# The handler disarms the timer, counts the interrupt in s1 and returns.
# A failure reports TESTNUM = N + 2.

#include "riscv_test.h"
#include "test_macros.h"

#define MAX_N   48
#define EXPECT  (6 * 4)
#define CSR_MTIMECMP   0x321
#define CSR_MTIMECMPH  0x322

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   t0, irq_handler
  csrw mtvec, t0
  la   s5, one
  li   s3, 0                    # N
  li   s4, MAX_N
  li   s6, 0                    # total interrupts taken over the sweep

outer:
  addi TESTNUM, s3, 2
  li   s2, 0
  li   s1, 0
  li   t0, -1
  csrw CSR_MTIMECMPH, t0        # disarm while programming
  csrr t0, time
  addi t0, t0, 12               # fixed setup cost so N=0 lands at body start
  add  t0, t0, s3
  csrw CSR_MTIMECMP, t0
  csrw CSR_MTIMECMPH, zero      # arm
  li   t0, 0x80
  csrs mie, t0                  # MTIE
  csrsi mstatus, 8              # MIE

  .rept 4
  addi s2, s2, 1
  lw   t1, 0(s5)                # t1 = 1
  add  s2, s2, t1               # load-use stall
  addi s2, s2, 1
  beq  zero, zero, 1f           # taken branch
  addi s2, s2, 100              # wrong path
1:
  addi s2, s2, 1
  addi s2, s2, 1
  addi s2, s2, 1
  .endr

  csrci mstatus, 8
  li   t0, EXPECT
  bne  s2, t0, fail
  li   t0, 1
  bgtu s1, t0, fail             # never more than one interrupt
  add  s6, s6, s1

  addi s3, s3, 1
  blt  s3, s4, outer

  # the sweep must actually have interrupted the body most of the time
  li   TESTNUM, 100
  li   t0, MAX_N / 2
  bltu s6, t0, fail

  TEST_PASSFAIL

  .align 2
irq_handler:
  csrr t6, mcause
  bgez t6, trap_vector          # exceptions / ecall: hand to the env handler
  addi s1, s1, 1
  li   t6, -1
  csrw CSR_MTIMECMPH, t6        # disarm (clears the pending bit)
  mret

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
one: .word 1
RVTEST_DATA_END
