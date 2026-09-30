#!/usr/bin/env python3

import atheris
import sys
import fuzz_helpers

# instrument_imports MUST name the package explicitly. With a bare instrument_imports(), atheris
# skips modules it treats as site-packages — and conllu is installed with `pip install -e .`, so the
# library was NOT instrumented: the target executed millions of inputs in Mayhem while recording
# edges=0 (savantenvs/conllu run #1: 1.7M tests, 0 edges). The integrated pynmea2 port uses the same
# explicit form, `instrument_imports(include=['pynmea2'])`, and records real edges.
#
# conllu.exceptions is imported INSIDE the block for the same reason: pulled in afterwards it would
# load uninstrumented, losing coverage of the error paths this harness deliberately exercises.
with atheris.instrument_imports(include=['conllu']):
    import conllu
    from conllu.exceptions import ParseException


def TestOneInput(data):
    fdp = fuzz_helpers.EnhancedFuzzedDataProvider(data)
    text = fdp.ConsumeRemainingString()
    # Drive both top-level parse entry points the original fork exercised.
    # Pick which one to run based on a leading byte so both code paths get hit.
    choice = data[0] % 2 if data else 0
    try:
        if choice == 0:
            sentences = conllu.parse(text)
            # Force lazy work: serialization + tree building of each sentence.
            for sentence in sentences:
                sentence.serialize()
                sentence.to_tree()
        else:
            trees = conllu.parse_tree(text)
            for tree in trees:
                tree.serialize()
    except (ParseException, ValueError, IndexError, KeyError):
        # ParseException is conllu's declared error for malformed input.
        # ValueError/IndexError/KeyError surface from int()/field access on
        # adversarial-but-non-crashing input. RecursionError is NOT caught here:
        # this backport reproduces mayhemheroes run 12, an unbounded recursion in
        # conllu/models.py _create_tree (parse_tree on a cyclic/deep head mapping)
        # that the live harness deliberately swallows as accepted risk. Everything
        # else propagates as a real finding.
        return -1


def main():
    atheris.Setup(sys.argv, TestOneInput)
    atheris.Fuzz()


if __name__ == "__main__":
    main()
