#!/usr/bin/env bash
#
# Outcome check: an image file's bare path alone on a line draws the image.
#
#   scripts/verify-image-paths.sh [checkout]        default: this script's checkout
#
# Runs the whole suite once, through scripts/check-test-failures.sh, and reads its log: each line
# below is shown by named tests in BarePathImageTests that draw the real editor view offscreen
# (rendered pixels, no window, no focus taken, no privacy prompt). Not covered: whether macOS lets
# the app read a dragged screenshot's temp file; only a person's drag shows that.
#
# Exit: 0 PASS · 1 FAIL · 2 NOT RUN (no such checkout, or the suite did not build or run).
set -uo pipefail

root="${1:-$(dirname "${BASH_SOURCE[0]}")/..}"
cd "$root" 2>/dev/null && [[ -x scripts/check-test-failures.sh ]] || { echo "NOT RUN: no checkout at $root"; exit 2; }
log="$(mktemp)"
trap 'rm -f "$log"' EXIT

TEST_LOG="$log" scripts/check-test-failures.sh >/dev/null 2>&1
suite=$?
if ! grep -qE 'Executed [0-9]+ tests?' "$log"; then
  grep -E 'error:' "$log" | head -5
  echo "NOT RUN: the suite did not build or run"
  exit 2
fi

fail=0
check() {  # <what it shows> <test>...
  local what="$1" verdict=PASS t; shift
  for t in "$@"; do   # XCTest's line, or the Command Line Tools shim's
    grep -qE "BarePathImageTests $t\]' passed|^PASS BarePathImageTests\.$t " "$log" || { verdict="FAIL ($t)"; fail=1; }
  done
  echo "$verdict: $what"
}
check "a bare path on the last line, under text, draws the image's pixels" testBarePathOnLastLineDrawsItsPixels \
  testRedrawingOnlyTheImagePartDrawsIt
check "caret on the line shows the path, elsewhere hides it" testCaretOnTheLineShowsThePath testWrappedSourceIsNotOverprinted
check "missing, non-image, http(s), in-sentence and in-code paths stay plain text" testBareForms testOtherLinesStayPlainText
check "the note's bytes on disk are unchanged" testPreviewLeavesTheFileUnchanged
check "![alt](path) still draws, last line included" testMarkdownImageOnLastLineDrawsItsPixels \
  testComposingAfterTheSourceKeepsTheImageInPlace testViewEndsRightBelowALastLineImage
if [[ $suite == 0 ]]; then echo "PASS: no suite failure beyond scripts/known-test-failures.txt"
else fail=1; echo "FAIL: suite failures beyond scripts/known-test-failures.txt"; grep -A20 '^### Tests' "$log"; fi
exit $fail
