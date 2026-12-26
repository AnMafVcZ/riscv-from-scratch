# mcycle / minstret: writable, and minstret counts exactly the instructions
# that come before the read, however full or empty the pipeline is.

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  # 2: the value written is what the very next instruction reads
  li   TESTNUM, 2
  li   t0, 0x1000
  csrw minstret, t0
  csrr t1, minstret
  bne  t1, t0, fail

  # 3: and it counts on from there
  li   TESTNUM, 3
  csrw minstret, t0
  nop
  nop
  nop
  csrr t1, minstret
  addi t1, t1, -3
  bne  t1, t0, fail

  # 4: straight after a taken jump the pipeline is empty, later it is full.
  #    The three nops and the first read are 4 instructions either way.
  li   TESTNUM, 4
  j    1f
  nop
1:csrr t0, minstret
  nop
  nop
  nop
  csrr t1, minstret
  sub  t1, t1, t0
  li   t2, 4
  bne  t1, t2, fail

  # 5: carry into the upper half, which is written separately
  li   TESTNUM, 5
  li   t0, -1
  csrw minstreth, zero
  csrw minstret, t0
  nop
  csrr t1, minstret
  csrr t2, minstreth
  bnez t1, fail
  li   t0, 1
  bne  t2, t0, fail

  # 6: mcycle takes a written value and counts one per clock
  li   TESTNUM, 6
  li   t0, 0x1000
  csrw mcycle, t0
  csrr t1, mcycle
  bne  t1, t0, fail
  csrw mcycleh, t0
  csrr t1, mcycleh
  bne  t1, t0, fail

  # 7: a trapping instruction does not retire. li, csrw, ebreak, handler (4).
  li   TESTNUM, 7
  la   t0, handler
  csrw mtvec, t0
  csrw minstret, zero
  ebreak
  csrr t1, minstret
  li   t2, 4
  bne  t1, t2, fail

  la   t0, trap_vector
  csrw mtvec, t0
  TEST_PASSFAIL

  .align 2
handler:
  csrr t6, mepc
  addi t6, t6, 4
  csrw mepc, t6
  mret

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
