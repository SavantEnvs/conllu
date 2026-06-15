#!/usr/bin/python3
"""run_tests.py — RUN conllu's own pytest suite and print a parseable summary.

Invoked via the `/mayhem/conllu-tests` ELF launcher (NOT python directly), so the verify-repo
sabotage oracle can neuter it and prove the test oracle is BEHAVIORAL.

Why the launcher matters (§6.3 anti-reward-hacking): the gate LD_PRELOADs a constructor that
_exit(0)s every NON-system executable, sparing /usr/bin, /bin, … so the shell harness still runs.
test.sh used to invoke /mayhem/test-venv/bin/python -- but a venv's `python` is a SYMLINK to the
system interpreter, so /proc/self/exe resolves under /usr/bin and the sabotage SPARED it. The suite
then ran normally under sabotage, indistinguishable from a clean run, and the gate correctly called
the oracle reward-hackable. Going through an ELF at /mayhem/conllu-tests fixes that: the launcher is
NOT under a system path, so it is neutered, no RUNTESTS line is printed, and test.sh fails.

Prints exactly one summary line:

    RUNTESTS tests=<n> passed=<p> failed=<f> skipped=<s>

Exit 0 iff failed == 0. mayhem/test.sh parses that line into a CTRF report.
"""
from __future__ import annotations

import sys
import xml.etree.ElementTree as ET

import pytest

XML = "/tmp/conllu-junit.xml"
TESTS_DIR = "/mayhem/tests"


def main() -> int:
    pytest.main(["-q", "-p", "no:cacheprovider", TESTS_DIR, "--junitxml", XML])

    try:
        root = ET.parse(XML).getroot()
    except Exception as exc:  # no XML at all -> the suite never ran
        print(f"RUNTESTS tests=0 passed=0 failed=1 skipped=0  ({exc})")
        return 1

    suites = root.findall("testsuite") or ([root] if root.tag == "testsuite" else [])
    if not suites:
        print("RUNTESTS tests=0 passed=0 failed=1 skipped=0")
        return 1

    tests = failed = skipped = 0
    for s in suites:
        tests += int(s.get("tests", 0))
        failed += int(s.get("failures", 0)) + int(s.get("errors", 0))
        skipped += int(s.get("skipped", 0))
    passed = tests - failed - skipped

    # A suite that collected nothing is not a passing oracle.
    if tests == 0:
        print("RUNTESTS tests=0 passed=0 failed=1 skipped=0")
        return 1

    print(f"RUNTESTS tests={tests} passed={passed} failed={failed} skipped={skipped}")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
