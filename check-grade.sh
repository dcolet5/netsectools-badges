#!/usr/bin/env bash
# Reads the overall grade of a NetSecTools domain audit and fails when it is below the minimum.
# Inputs come from environment variables (see action.yml). Works outside GitHub Actions too.
set -euo pipefail

base_url="${INPUT_BASE_URL:-https://netsectools.com}"
base_url="${base_url%/}"
min_grade="$(printf '%s' "${INPUT_MIN_GRADE:-B}" | tr '[:lower:]' '[:upper:]' | tr -d '[:space:]')"
fail_on_partial="$(printf '%s' "${INPUT_FAIL_ON_PARTIAL:-false}" | tr '[:upper:]' '[:lower:]')"

# Accept "example.com", "https://example.com/" or "Example.com:443": keep the host only.
domain="$(printf '%s' "${INPUT_DOMAIN:-}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
domain="${domain#*://}"
domain="${domain%%/*}"
domain="${domain%%:*}"
domain="${domain%.}"

summary_file="${GITHUB_STEP_SUMMARY:-/dev/null}"
output_file="${GITHUB_OUTPUT:-/dev/null}"

fail() {
  echo "::error title=Domain security grade::$1"
  exit 1
}

if [[ ! "$domain" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$ ]]; then
  fail "Invalid domain: '${INPUT_DOMAIN:-}'"
fi
case "$min_grade" in
  A|B|C|D|F) ;;
  *) fail "min-grade must be A, B, C, D or F (got '${INPUT_MIN_GRADE:-}')" ;;
esac

rank() {
  case "$1" in A) echo 1 ;; B) echo 2 ;; C) echo 3 ;; D) echo 4 ;; *) echo 5 ;; esac
}

badge_url="$base_url/api/badge?domain=$domain&type=audit"
report_url="https://netsectools.com/domain-audit/?domain=$domain"

svg=""
for attempt in 1 2 3; do
  if svg="$(curl -fsS --max-time 30 -H 'user-agent: netsectools-audit-action/1' "$badge_url")"; then
    break
  fi
  svg=""
  if [ "$attempt" -lt 3 ]; then
    echo "Badge request failed (attempt $attempt of 3), retrying in 10 s"
    sleep 10
  fi
done
[ -n "$svg" ] || fail "Could not reach $badge_url"

label="$(printf '%s' "$svg" | grep -o 'aria-label="[^"]*"' | head -n 1 | sed -e 's/^aria-label="//' -e 's/"$//' || true)"
value="${label#*: }"

if [[ ! "$value" =~ ^([A-F])\ \(([0-9]{1,3})%\)(\*?)$ ]]; then
  fail "No grade for $domain (the badge says: '${value:-nothing}'). Check that the domain is public and reachable."
fi
grade="${BASH_REMATCH[1]}"
score="${BASH_REMATCH[2]}"
partial=false
[ -n "${BASH_REMATCH[3]}" ] && partial=true

{
  echo "grade=$grade"
  echo "score=$score"
  echo "partial=$partial"
  echo "report-url=$report_url"
} >> "$output_file"

{
  echo "### Domain security grade: $domain"
  echo
  echo "[![security audit]($badge_url)]($report_url)"
  echo
  echo "| Grade | Score | Minimum | Complete |"
  echo "| --- | --- | --- | --- |"
  echo "| $grade | $score% | $min_grade | $([ "$partial" = true ] && echo 'no, a check could not run' || echo yes) |"
  echo
  echo "[Full report and fixes]($report_url)"
} >> "$summary_file"

echo "$domain: grade $grade ($score%)$([ "$partial" = true ] && echo ', partial'), minimum $min_grade"

if [ "$partial" = true ]; then
  msg="Part of the audit for $domain could not run because an outside service was down, so the grade is based on fewer checks."
  if [ "$fail_on_partial" = true ]; then
    fail "$msg"
  fi
  echo "::warning title=Partial grade::$msg"
fi

if [ "$(rank "$grade")" -gt "$(rank "$min_grade")" ]; then
  fail "$domain scored $grade ($score%), below the minimum $min_grade. See $report_url"
fi

echo "Passed: $grade is at or above $min_grade."
