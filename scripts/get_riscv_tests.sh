#!/usr/bin/env bash
# Clone the official riscv-tests (with its env submodule) into third_party/.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
git clone --recursive https://github.com/riscv-software-src/riscv-tests "$ROOT/third_party/riscv-tests"
