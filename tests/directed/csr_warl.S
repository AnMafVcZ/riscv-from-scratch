# CSR contents: trap CSRs are writable by software, and fields this M-mode-only
# core does not have never read back as something it cannot do.

#include "riscv_test.h"
#include "test_macros.h"

# write value to csr, expect it to read back as expected
#define READBACK(num, csr, value, expected) \
  li   TESTNUM, num;            \
  li   t0, value;               \
  csrw csr, t0;                 \
  csrr t1, csr;                 \
  li   t2, expected;            \
  bne  t1, t2, fail

RVTEST_RV32U
RVTEST_CODE_BEGIN

  # mcause and mtval are read-write registers. A trap handler that nests or
  # switches context has to be able to restore them.
  READBACK(2,  mcause, 0x80000007, 0x80000007)
  READBACK(3,  mcause, 5, 5)
  READBACK(4,  mtval, 0xdeadbeef, 0xdeadbeef)

  # mepc[1:0] is always zero without the C extension
  READBACK(5,  mepc, 0x80000103, 0x80000100)

  # mtvec: only direct mode exists, so MODE always reads 0
  READBACK(6,  mtvec, 0x80000101, 0x80000100)
  READBACK(7,  mtvec, 0x80000102, 0x80000100)

  # mstatus: MPP is always M (11), only MIE and MPIE hold a value
  READBACK(8,  mstatus, 0, 0x1800)
  READBACK(9,  mstatus, 0xfffffff7, 0x1880)

  # mie: only the timer bit can ever be pending
  READBACK(10, mie, 0xffffffff, 0x80)

  # set/clear forms obey the same rules
  li   TESTNUM, 11
  li   t0, 0x80000200
  csrw mepc, t0
  csrsi mepc, 7
  csrr t1, mepc
  li   t2, 0x80000204
  bne  t1, t2, fail

  li   TESTNUM, 12
  li   t0, -1
  csrc mstatus, t0
  csrr t1, mstatus
  li   t2, 0x1800
  bne  t1, t2, fail

  # 13: mret with a misaligned mepc lands on the aligned address
  li   TESTNUM, 13
  la   t0, 1f
  addi t0, t0, 2
  csrw mepc, t0
  mret
  j    fail
1:

  csrw mie, zero
  la   t0, trap_vector
  csrw mtvec, t0
  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
