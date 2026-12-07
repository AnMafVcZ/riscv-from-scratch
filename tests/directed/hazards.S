# Pipeline hazard regressions. Each case reproduces one bug that existed in
# the original 5-stage pipeline. Runs in the riscv-tests "p" environment, so it
# reports PASS/FAIL through tohost like the official tests.
# A failure reports the TESTNUM of the case that broke.

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la s0, tdat

  #---------------------------------------------------------------------------
  # 2: branch must compare FORWARDED operands (EX/MEM and MEM/WB), not the
  #    values read in ID. Old core compared 0 == 0 and took this branch.
  #---------------------------------------------------------------------------
  li TESTNUM, 2
  addi x1, x0, 5
  addi x2, x0, 3
  beq  x1, x2, fail

  #---------------------------------------------------------------------------
  # 3: JAL must write pc+4 to rd. Old core wrote the jump target.
  #---------------------------------------------------------------------------
  li TESTNUM, 3
  la   t0, 1f
  jal  x1, 2f
1:j    fail
2:bne  x1, t0, fail

  #---------------------------------------------------------------------------
  # 4: JALR must write pc+4 to rd.
  #---------------------------------------------------------------------------
  li TESTNUM, 4
  la   t0, 1f
  la   t1, 2f
  jalr x5, 0(t1)
1:j    fail
2:bne  x5, t0, fail

  #---------------------------------------------------------------------------
  # 5: an instruction after a taken branch must not commit. Old core resolved
  #    branches in MEM but only flushed IF/ID and ID/EX, so this store ran.
  #---------------------------------------------------------------------------
  li TESTNUM, 5
  sw   zero, 0(s0)
  li   t1, 0x55
  beq  zero, zero, 1f
  sw   t1, 0(s0)           # wrong path
  nop
  nop
1:lw   t2, 0(s0)
  bnez t2, fail

  #---------------------------------------------------------------------------
  # 6: register file write-then-read in the same cycle (WB writes while ID
  #    reads, 3 instructions apart). Old core returned the stale value.
  #---------------------------------------------------------------------------
  li TESTNUM, 6
  li   t0, 0
  li   t0, 7
  nop
  nop
  addi t1, t0, 0
  li   t2, 7
  bne  t1, t2, fail

  #---------------------------------------------------------------------------
  # 7: EX/MEM forwarding of a CSR read. Old core forwarded the ALU result
  #    instead of the CSR value.
  #---------------------------------------------------------------------------
  li TESTNUM, 7
  li   t0, 0x1234
  csrw mscratch, t0
  csrr t1, mscratch
  addi t2, t1, 0           # needs t1 from EX/MEM
  bne  t2, t0, fail
  csrr t1, mscratch
  nop
  addi t2, t1, 0           # needs t1 from MEM/WB
  bne  t2, t0, fail

  #---------------------------------------------------------------------------
  # 8: load-use stall in the same cycle as a branch redirect. With MEM-stage
  #    resolution the frozen PC dropped the redirect and the wrong path ran.
  #---------------------------------------------------------------------------
  li TESTNUM, 8
  li   t4, 0
  beq  zero, zero, 1f
  lw   t1, 0(s0)           # wrong path load
  addi t3, t1, 1           # wrong path, load-use dependent
  addi t4, x0, 1           # wrong path
  addi t4, t4, 1           # wrong path
1:bnez t4, fail

  #---------------------------------------------------------------------------
  # 9: SRA must shift in the sign bit.
  #---------------------------------------------------------------------------
  li TESTNUM, 9
  li   t0, 0x80000000
  srai t1, t0, 4
  li   t2, 0xf8000000
  bne  t1, t2, fail

  #---------------------------------------------------------------------------
  # 10: LUI / AUIPC must use the immediate.
  #---------------------------------------------------------------------------
  li TESTNUM, 10
  li   x7, 0x777
  lui  t0, 0x12345
  li   t1, 0x12345000
  bne  t0, t1, fail
1:auipc t0, 0
  la   t1, 1b
  bne  t0, t1, fail

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
tdat: .word 0
RVTEST_DATA_END
