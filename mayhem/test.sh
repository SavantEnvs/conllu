#!/usr/bin/env bash
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
cd "$SRC"

emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# PATCH-grade BEHAVIORAL oracle. conllu's own suite (tests/test_models.py, tests/test_integration.py)
# is known-answer: it asserts parsed CoNLL-U token/metadata VALUES and round-trip serialization, not
# exit codes.
#
# It is driven through the /mayhem/conllu-tests ELF launcher, NOT python directly. That is what makes
# it survive the verify-repo sabotage check (SPEC 6.3): the gate LD_PRELOADs a constructor that
# _exit(0)s every NON-system executable, sparing /usr/bin, /bin, ... . This script used to call
# /mayhem/test-venv/bin/python -- and a venv's `python` is a SYMLINK to the system interpreter, so
# /proc/self/exe resolved under /usr/bin and the sabotage SPARED it. The suite then ran normally
# while sabotaged, indistinguishable from a clean run, and the gate correctly reported
# "oracle is REWARD-HACKABLE". /mayhem/conllu-tests is not under a system path, so under sabotage it
# exits before pytest runs, no RUNTESTS line appears, and this script FAILS -- which is the point.
if [ ! -x /mayhem/conllu-tests ]; then
  echo "FATAL: /mayhem/conllu-tests launcher missing - run mayhem/build.sh first" >&2
  emit_ctrf "pytest" 0 1 0
  exit 2
fi

echo "=== running pytest (conllu known-answer suite) via /mayhem/conllu-tests ==="
out="$(/mayhem/conllu-tests 2>&1)"; rc=$?
echo "$out"

line="$(printf '%s\n' "$out" | sed -n 's/^RUNTESTS //p' | head -1)"
if [ -z "$line" ]; then
  # No summary line: the suite did not run (neutered launcher under the sabotage oracle, an import
  # error, or a crash). That is a FAILURE - never pass vacuously.
  echo "no RUNTESTS summary line from the test runner (rc=$rc)" >&2
  emit_ctrf "pytest" 0 1 0
  exit 1
fi

tests=$(echo "$line"   | sed -n 's/.*tests=\([0-9][0-9]*\).*/\1/p')
passed=$(echo "$line"  | sed -n 's/.*passed=\([0-9][0-9]*\).*/\1/p')
failed=$(echo "$line"  | sed -n 's/.*failed=\([0-9][0-9]*\).*/\1/p')
skipped=$(echo "$line" | sed -n 's/.*skipped=\([0-9][0-9]*\).*/\1/p')

if [ -z "$tests" ] || [ "$tests" -eq 0 ]; then
  echo "test runner collected no tests" >&2
  emit_ctrf "pytest" 0 1 "${skipped:-0}"
  exit 1
fi

emit_ctrf "pytest" "${passed:-0}" "${failed:-0}" "${skipped:-0}"
[ "${failed:-1}" -eq 0 ] || exit 1
exit 0
