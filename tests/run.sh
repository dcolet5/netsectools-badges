#!/usr/bin/env bash
# Runs check-grade.sh against fixed badge files served locally, so the pass, fail and warning paths are tested
# without depending on a live domain. Usage: bash tests/run.sh
set -uo pipefail
cd "$(dirname "$0")/.."

port=8765
python3 -m http.server "$port" --bind 127.0.0.1 --directory tests/fixtures >/dev/null 2>&1 &
server=$!
trap 'kill $server 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -s "http://127.0.0.1:$port/" >/dev/null && break; sleep 0.1; done

failures=0
# case: fixture, min grade, fail on partial, domain, expected exit code, text the output must contain
run() {
  local fixture=$1 min=$2 partial=$3 domain=$4 want=$5 text=$6 out code
  out="$(INPUT_BASE_URL="http://127.0.0.1:$port/$fixture" INPUT_DOMAIN="$domain" INPUT_MIN_GRADE="$min" \
    INPUT_FAIL_ON_PARTIAL="$partial" GITHUB_OUTPUT=/dev/null GITHUB_STEP_SUMMARY=/dev/null bash check-grade.sh 2>&1)"
  code=$?
  if [ "$code" -eq "$want" ] && [[ "$out" == *"$text"* ]]; then
    echo "ok   $fixture min=$min partial=$partial domain=$domain"
  else
    echo "FAIL $fixture min=$min partial=$partial domain=$domain: exit $code (want $want)"
    echo "$out" | sed 's/^/     /'
    failures=$((failures + 1))
  fi
}

run grade-a          B false example.com            0 'Passed: A is at or above B'
run grade-a          a false https://Example.com/x  0 'example.com: grade A (94%)'
run grade-c          B false example.com            1 'scored C (70%), below the minimum B'
run grade-c          C false example.com            0 'Passed: C is at or above C'
run grade-b-partial  B false example.com            0 '::warning title=Partial grade::'
run grade-b-partial  B true  example.com            1 'could not run'
run grade-b-partial  A false example.com            1 'below the minimum A'
run no-grade         F false example.com            1 "the badge says: 'error'"
run grade-a          E false example.com            1 'min-grade must be A, B, C, D or F'
run grade-a          B false 'not a domain'         1 'Invalid domain'
run missing          B false example.com            1 'Could not reach'

# Outputs are written for later steps.
outputs="$(mktemp)"
INPUT_BASE_URL="http://127.0.0.1:$port/grade-b-partial" INPUT_DOMAIN=example.com GITHUB_OUTPUT="$outputs" \
  GITHUB_STEP_SUMMARY=/dev/null bash check-grade.sh >/dev/null 2>&1
if grep -qx 'grade=B' "$outputs" && grep -qx 'score=88' "$outputs" && grep -qx 'partial=true' "$outputs"; then
  echo "ok   outputs"
else
  echo "FAIL outputs"; cat "$outputs"; failures=$((failures + 1))
fi
rm -f "$outputs"

[ "$failures" -eq 0 ] && echo "All tests passed." || { echo "$failures test(s) failed."; exit 1; }
