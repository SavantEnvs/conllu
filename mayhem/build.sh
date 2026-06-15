#!/usr/bin/env bash
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -g}"
: "${CC:=clang}" ; : "${CXX:=clang++}"
: "${MAYHEM_JOBS:=$(nproc)}"
export CC CXX MAYHEM_JOBS

cd "$SRC"

# NOTE (removed): this used to build /mayhem/test-venv and pip-install conllu+pytest into it, for
# mayhem/test.sh to run pytest from. test.sh no longer uses it -- it drives the suite through the
# /mayhem/conllu-tests ELF launcher, which execs the SYSTEM python3 -- so the venv was dead weight
# AND a network dependency on every build.sh re-run, breaking the air-gapped re-run gate (6.5).
# NOTE: these go to the SYSTEM python3, not a venv, because the ELF launchers exec `python3`.
# pytest is needed here too: mayhem/run_tests.py imports it, and installing it only into
# /mayhem/test-venv leaves the launcher's interpreter without it (ModuleNotFoundError at build time).
pysys_install() {
  python3 -m pip install --break-system-packages "$@" >/dev/null 2>&1 \
    || python3 -m pip install "$@"
}
# Air-gapped re-run (SPEC 6.2 item 9 / 6.5): the PATCH tier re-runs build.sh with NO network, so
# every install must be a no-op once already satisfied. Probe the import first and only reach for pip
# when it is genuinely missing; a bare `pip install` would try the network on every re-run and fail.
# Probe from a NEUTRAL cwd. Run from $SRC this would import the in-tree package directory and report
# "already installed" even when nothing is installed -- which is exactly what happened: the guard
# skipped `pip install -e .`, and at fuzz time python sets sys.path[0] to the SCRIPT's dir
# (/mayhem/mayhem), not $SRC, so the harness died with ModuleNotFoundError and libFuzzer never
# iterated. Probing from /tmp reflects a real install.
have() { (cd /tmp && python3 -c "import $1") >/dev/null 2>&1; }
have atheris || pysys_install atheris
have pytest  || pysys_install pytest
have conllu  || pysys_install -e .

# ---------------------------------------------------------------------------
# ELF launchers (replacing the PyInstaller --onefile binary).
#
# Two reasons the PyInstaller build had to go:
#
#  1. DEBUG INFO. SPEC 6.2 item 10 requires .debug_info at DWARF < 4 on every target, and
#     verify-repo.sh reads it off the cmd binary. A PyInstaller --onefile bootloader carries none, so
#     the gate failed with "/mayhem/fuzz-parse missing .debug_info". A launcher we compile ourselves
#     carries DWARF-3 because we pass $DEBUG_FLAGS.
#
#  2. The ORACLE. See mayhem/run_tests.py: the sabotage check neuters non-system executables, and a
#     venv python is a symlink to the SPARED system interpreter. Driving the suite through an ELF
#     under /mayhem is what makes the oracle behavioral.
#
# This mirrors the pattern proven by the integrated pynmea2 port (same target name, fuzz-parse),
# where launcher + exec records real edges in Mayhem.
#
# $DEBUG_FLAGS threads DWARF < 4 onto the shims: clang-19's plain `-g` emits DWARF-5, which Mayhem's
# triage cannot read, so force DWARF-3 explicitly.
: "${DEBUG_FLAGS:=-gdwarf-3}"
# conllu is pure Python, so $SANITIZER_FLAGS is not applied to the exec shims (instrumenting a pure
# exec wrapper adds ASan noise on the wrapper and never touches the fuzzed Python). The real fuzzed
# code runs under Atheris/libFuzzer at runtime. Echoed for parity so an override stays visible.
echo "SANITIZER_FLAGS=${SANITIZER_FLAGS:-<unset>} (pure-Python project; not applied to the exec shims)"
echo "DEBUG_FLAGS=$DEBUG_FLAGS"

build_launcher() {
  local out="$1" script="$2"
  echo "--- compiling launcher /mayhem/$out -> $script ---"
  # Dynamically linked (default) so the verify-repo sabotage oracle's LD_PRELOAD can reach it.
  "$CC" $DEBUG_FLAGS -O1 -DPY_SCRIPT="\"$script\"" -o "/mayhem/$out" mayhem/launcher.c
  chmod +x "/mayhem/$out"
}

# Fuzz target: the preserved Atheris harness.
build_launcher fuzz-parse /mayhem/mayhem/fuzz-parse.py
# Test-oracle runner: drives the real pytest suite through an ELF so the sabotage check can neuter it.
build_launcher conllu-tests /mayhem/mayhem/run_tests.py

echo "build.sh complete:"
ls -la /mayhem/fuzz-parse /mayhem/conllu-tests
