# Which CSR accesses trap. Writing a read-only CSR (address bits 11:10 = 11) and
# touching a CSR that does not exist must raise an illegal instruction.
# CSRRS/CSRRC with rs1 = x0 (or a zero immediate) only read, so they are fine
# on read-only CSRs. The handler records mcause/mtval/mepc in s1/s2/s3.

#include "riscv_test.h"
#include "test_macros.h"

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

#define READS(num, csr, expected) \
  li TESTNUM, num;              \
  li s1, 0;                     \
  li t2, 0x77;                  \
  csrr t2, csr;                 \
  bnez s1, fail;                \
  li t0, expected;              \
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
  li   t1, 1

  # writes to read-only CSRs
  ILLEGAL(2,  csrrw  t2, mhartid, t1)
  ILLEGAL(3,  csrrw  t2, mhartid, x0)      # CSRRW always writes, even x0
  ILLEGAL(4,  csrrs  t2, cycle, t1)
  ILLEGAL(5,  csrrc  t2, cycle, t1)
  ILLEGAL(6,  csrrsi t2, instret, 1)
  ILLEGAL(7,  csrrwi t2, time, 0)

  # reads of the same registers are fine
  LEGAL(10, csrrs  t2, cycle, x0)
  LEGAL(11, csrrc  t2, cycle, x0)
  LEGAL(12, csrrsi t2, instret, 0)
  LEGAL(13, csrrci t2, timeh, 0)

  # CSRs this core does not have
  ILLEGAL(20, csrr t2, satp)
  ILLEGAL(21, csrr t2, sstatus)
  ILLEGAL(22, csrr t2, medeleg)            # needs S-mode
  ILLEGAL(23, csrr t2, mcounteren)         # needs U-mode
  ILLEGAL(24, csrr t2, menvcfg)            # needs U-mode
  ILLEGAL(25, csrr t2, pmpcfg0)            # no memory protection
  ILLEGAL(26, csrw pmpaddr0, t1)
  ILLEGAL(27, csrr t2, 0x7b0)              # dcsr: debug mode only
  ILLEGAL(28, csrr t2, 0x7c0)              # custom, not used here
  ILLEGAL(29, csrr t2, 0x000)

  # CSRs every machine-mode core must have, zero where nothing is implemented
  READS(40, mvendorid, 0)
  READS(41, marchid, 0)
  READS(42, mimpid, 0)
  READS(43, mhartid, 0)
  READS(44, mconfigptr, 0)
  READS(45, mstatush, 0)
  READS(46, misa, 0x40000100)
  READS(47, mhpmcounter3, 0)
  READS(48, mhpmcounter31h, 0)
  READS(49, mhpmevent31, 0)
  READS(50, tselect, 0)                    # no debug triggers

  # writes to read/write CSRs with hardwired contents are ignored, not trapped
  LEGAL(60, csrw misa, x0)
  READS(61, misa, 0x40000100)
  LEGAL(62, csrw mhpmevent3, t1)
  READS(63, mhpmevent3, 0)
  LEGAL(64, csrw mip, t1)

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
RVTEST_DATA_END
