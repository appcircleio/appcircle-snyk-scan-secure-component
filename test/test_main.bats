#!/usr/bin/env bats
# Unit tests for main.sh (Snyk Scan Security component).
#
# No real network, toolchain or filesystem access outside BATS_TEST_TMPDIR:
# `npm`, `snyk` and `snyk-to-html` are replaced by PATH shims that only record
# their arguments, and the wrapper functions are overridden in unit tests.

bats_require_minimum_version 1.5.0

MAIN_SH="${BATS_TEST_DIRNAME}/../main.sh"

setup() {
  export HOME="${BATS_TEST_TMPDIR}/home"
  export STUB_LOG="${BATS_TEST_TMPDIR}/calls.log"
  export STUB_BIN="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "$HOME" "$STUB_BIN" "${BATS_TEST_TMPDIR}/repo" "${BATS_TEST_TMPDIR}/output"
  : > "$STUB_LOG"

  # PATH shims: record "<tool> <args>" and never touch the network.
  cat > "${STUB_BIN}/npm" <<'EOF'
#!/bin/bash
echo "npm $*" >> "$STUB_LOG"
exit "${NPM_STUB_EXIT:-0}"
EOF
  cat > "${STUB_BIN}/snyk" <<'EOF'
#!/bin/bash
echo "snyk $*" >> "$STUB_LOG"
case "$1" in
  auth) exit 0 ;;
  monitor) echo "Explore this snapshot at https://app.snyk.io/org/my-org/project/1234 now" ;;
  *) echo '{"vulnerabilities":[]}' ;;
esac
exit "${SNYK_STUB_EXIT:-0}"
EOF
  cat > "${STUB_BIN}/snyk-to-html" <<'EOF'
#!/bin/bash
cat > /dev/null
echo "snyk-to-html $*" >> "$STUB_LOG"
exit "${SNYK_TO_HTML_STUB_EXIT:-0}"
EOF
  chmod +x "${STUB_BIN}/npm" "${STUB_BIN}/snyk" "${STUB_BIN}/snyk-to-html"
  export PATH="${STUB_BIN}:${PATH}"

  # Baseline environment for a valid run.
  export AC_SNYK_CREATE_REPORT="no"
  export AC_REPOSITORY_DIR="${BATS_TEST_TMPDIR}/repo"
  export AC_SYK_CLI_COMMAND="test"
  export AC_OUTPUT_DIR="${BATS_TEST_TMPDIR}/output"
  export AC_ENV_FILE_PATH="${BATS_TEST_TMPDIR}/env_file"
  export AC_SNYK_AUTH_TOKEN="dummy-token"
  export AC_SNYK_ORGANIZATION="my-org"
  export AC_SNYK_ADD_ARG=""
  export AC_SNYK_FAIL_ON_ISSUES="yes"
  export AC_SNYK_SEVERITY_THRESHOLD="low"
  export AC_SNYK_MONITOR="no"
  : > "$AC_ENV_FILE_PATH"

  cd "${BATS_TEST_TMPDIR}"
}

# Runs main.sh as a separate process. Usage: run_main [env args...]
# e.g. run_main -u AC_SYK_CLI_COMMAND   or   run_main AC_SYK_CLI_COMMAND=
run_main() {
  run --separate-stderr env "$@" bash "$MAIN_SH"
}

# Sources main.sh and calls run_test under the same shell options the step uses.
run_test_strict() {
  (
    set -e
    set -o pipefail
    run_test "$@"
  )
}

load_main() {
  # shellcheck source=../main.sh
  source "$MAIN_SH"
}

calls() {
  cat "$STUB_LOG"
}

# ---------------------------------------------------------------------------
# Loading
# ---------------------------------------------------------------------------

@test "main.sh can be sourced without running the step" {
  load_main
  [ ! -s "$STUB_LOG" ]
  declare -F run_test
  declare -F main
}

# ---------------------------------------------------------------------------
# run_test()
# ---------------------------------------------------------------------------

@test "run_test: happy path without report composes the snyk command" {
  load_main
  run run_test_strict "test" "high" "no" "--all-projects"
  [ "$status" -eq 0 ]
  [ "$(calls)" = "snyk test --severity-threshold=high --all-projects" ]
  [ ! -s "$AC_ENV_FILE_PATH" ]
}

@test "run_test: happy path with report pipes JSON into snyk-to-html and exports AC_SNYK_REPORT" {
  load_main
  export AC_SNYK_CREATE_REPORT="yes"
  run run_test_strict "test" "medium" "yes" "--dev"
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$STUB_LOG")" = "snyk test --severity-threshold=medium --dev --json" ]
  [ "$(sed -n 2p "$STUB_LOG")" = "snyk-to-html -o ${AC_REPOSITORY_DIR}/snyk_report.html" ]
  [ "$(cat "$AC_ENV_FILE_PATH")" = "AC_SNYK_REPORT=${AC_OUTPUT_DIR}/snyk_report.html" ]
}

@test "run_test: uses AC_SYK_CLI_COMMAND for the subcommand (code test)" {
  load_main
  export AC_SYK_CLI_COMMAND="code test"
  run run_test_strict "code test" "low" "no" ""
  [ "$status" -eq 0 ]
  [ "$(calls)" = "snyk code test --severity-threshold=low" ]
}

@test "run_test: empty input still invokes snyk with an empty threshold" {
  load_main
  export AC_SYK_CLI_COMMAND=""
  run run_test_strict "" "" "" ""
  [ "$status" -eq 0 ]
  [ "$(calls)" = "snyk --severity-threshold=" ]
}

@test "run_test: error branch when snyk reports issues" {
  load_main
  snyk_cli() { echo "snyk $*" >> "$STUB_LOG"; return 1; }
  run run_test_strict "test" "low" "no" ""
  [ "$status" -ne 0 ]
  [ "$(calls)" = "snyk test --severity-threshold=low" ]
}

@test "run_test: error branch when snyk fails while creating a report" {
  load_main
  export AC_SNYK_CREATE_REPORT="yes"
  export SNYK_STUB_EXIT=1
  run run_test_strict "test" "low" "yes" ""
  [ "$status" -ne 0 ]
  [ ! -s "$AC_ENV_FILE_PATH" ]
}

@test "run_test: error branch when snyk-to-html fails" {
  load_main
  export AC_SNYK_CREATE_REPORT="yes"
  snyk_to_html_cli() { cat > /dev/null; return 2; }
  run run_test_strict "test" "low" "yes" ""
  [ "$status" -ne 0 ]
  [ ! -s "$AC_ENV_FILE_PATH" ]
}

@test "run_test: error branch when the repository directory does not exist" {
  load_main
  export AC_SNYK_CREATE_REPORT="yes"
  export AC_REPOSITORY_DIR="${BATS_TEST_TMPDIR}/does-not-exist"
  run run_test_strict "test" "low" "yes" ""
  [ "$status" -ne 0 ]
  [ ! -s "$STUB_LOG" ]
}

@test "run_test: error branch when AC_ENV_FILE_PATH is empty while creating a report" {
  load_main
  export AC_SNYK_CREATE_REPORT="yes"
  export AC_ENV_FILE_PATH=""
  run --separate-stderr run_test_strict "test" "low" "yes" ""
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"AC_ENV_FILE_PATH is not set"* ]]
}

# ---------------------------------------------------------------------------
# Full step (bash main.sh)
# ---------------------------------------------------------------------------

@test "main.sh: default run installs snyk, authenticates and runs the test" {
  run_main
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$STUB_LOG")" = "npm install -g snyk" ]
  [ "$(sed -n 2p "$STUB_LOG")" = "snyk auth dummy-token" ]
  [ "$(sed -n 3p "$STUB_LOG")" = "snyk test --severity-threshold=low" ]
  [ "$(wc -l < "$STUB_LOG" | tr -d ' ')" -eq 3 ]
}

@test "main.sh: report run installs snyk-to-html and exports AC_SNYK_REPORT" {
  run_main AC_SNYK_CREATE_REPORT=yes
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$STUB_LOG")" = "npm install -g snyk snyk-to-html" ]
  grep -qx "snyk test --severity-threshold=low --json" "$STUB_LOG"
  grep -qx "AC_SNYK_REPORT=${AC_OUTPUT_DIR}/snyk_report.html" "$AC_ENV_FILE_PATH"
}

@test "main.sh: monitor run exports the explore link" {
  run_main AC_SNYK_MONITOR=yes AC_SNYK_ADD_ARG=--all-projects
  [ "$status" -eq 0 ]
  grep -qx "snyk monitor --org=my-org --all-projects" "$STUB_LOG"
  grep -qx "AC_SNYK_MONITOR_EXPLORE_LINK=https://app.snyk.io/org/my-org/project/1234" "$AC_ENV_FILE_PATH"
}

@test "main.sh: fails when npm install fails" {
  run_main NPM_STUB_EXIT=1
  [ "$status" -ne 0 ]
  ! grep -q "^snyk " "$STUB_LOG"
}

# ---------------------------------------------------------------------------
# Environment variables: missing and empty
# ---------------------------------------------------------------------------

@test "env AC_SNYK_CREATE_REPORT missing: no report is created" {
  run_main -u AC_SNYK_CREATE_REPORT
  [ "$status" -eq 0 ]
  grep -qx "npm install -g snyk" "$STUB_LOG"
  ! grep -q "snyk-to-html" "$STUB_LOG"
  [ ! -s "$AC_ENV_FILE_PATH" ]
}

@test "env AC_SNYK_CREATE_REPORT empty: no report is created" {
  run_main AC_SNYK_CREATE_REPORT=
  [ "$status" -eq 0 ]
  grep -qx "npm install -g snyk" "$STUB_LOG"
  ! grep -q "snyk-to-html" "$STUB_LOG"
  [ ! -s "$AC_ENV_FILE_PATH" ]
}

@test "env AC_REPOSITORY_DIR missing: not needed when no report and no monitor" {
  run_main -u AC_REPOSITORY_DIR
  [ "$status" -eq 0 ]
  grep -qx "snyk test --severity-threshold=low" "$STUB_LOG"
}

@test "env AC_REPOSITORY_DIR empty: not needed when no report and no monitor" {
  run_main AC_REPOSITORY_DIR=
  [ "$status" -eq 0 ]
  grep -qx "snyk test --severity-threshold=low" "$STUB_LOG"
}

@test "env AC_SYK_CLI_COMMAND missing: snyk runs without a subcommand" {
  run_main -u AC_SYK_CLI_COMMAND
  [ "$status" -eq 0 ]
  grep -qx "snyk --severity-threshold=low" "$STUB_LOG"
}

@test "env AC_SYK_CLI_COMMAND empty: snyk runs without a subcommand" {
  run_main AC_SYK_CLI_COMMAND=
  [ "$status" -eq 0 ]
  grep -qx "snyk --severity-threshold=low" "$STUB_LOG"
}

@test "env AC_OUTPUT_DIR missing: report path is exported without a directory" {
  run_main -u AC_OUTPUT_DIR AC_SNYK_CREATE_REPORT=yes
  [ "$status" -eq 0 ]
  grep -qx "AC_SNYK_REPORT=/snyk_report.html" "$AC_ENV_FILE_PATH"
}

@test "env AC_OUTPUT_DIR empty: report path is exported without a directory" {
  run_main AC_OUTPUT_DIR= AC_SNYK_CREATE_REPORT=yes
  [ "$status" -eq 0 ]
  grep -qx "AC_SNYK_REPORT=/snyk_report.html" "$AC_ENV_FILE_PATH"
}

@test "env AC_ENV_FILE_PATH missing: report run fails with an explicit error" {
  run_main -u AC_ENV_FILE_PATH AC_SNYK_CREATE_REPORT=yes
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"AC_ENV_FILE_PATH is not set; cannot export AC_SNYK_REPORT."* ]]
}

@test "env AC_ENV_FILE_PATH empty: report run fails with an explicit error" {
  run_main AC_ENV_FILE_PATH= AC_SNYK_CREATE_REPORT=yes
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"AC_ENV_FILE_PATH is not set; cannot export AC_SNYK_REPORT."* ]]
}

@test "env AC_ENV_FILE_PATH missing: monitor run fails with an explicit error" {
  run_main -u AC_ENV_FILE_PATH AC_SNYK_MONITOR=yes
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"AC_ENV_FILE_PATH is not set; cannot export AC_SNYK_MONITOR_EXPLORE_LINK."* ]]
}

@test "env AC_ENV_FILE_PATH empty: monitor run fails with an explicit error" {
  run_main AC_ENV_FILE_PATH= AC_SNYK_MONITOR=yes
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"AC_ENV_FILE_PATH is not set; cannot export AC_SNYK_MONITOR_EXPLORE_LINK."* ]]
}

@test "env AC_ENV_FILE_PATH empty: not needed when no report and no monitor" {
  run_main AC_ENV_FILE_PATH=
  [ "$status" -eq 0 ]
}

@test "env AC_SNYK_AUTH_TOKEN missing: snyk auth is called without a token" {
  run_main -u AC_SNYK_AUTH_TOKEN
  [ "$status" -eq 0 ]
  grep -qx "snyk auth" "$STUB_LOG"
}

@test "env AC_SNYK_AUTH_TOKEN empty: snyk auth is called without a token" {
  run_main AC_SNYK_AUTH_TOKEN=
  [ "$status" -eq 0 ]
  grep -qx "snyk auth" "$STUB_LOG"
}

@test "env AC_SNYK_AUTH_TOKEN: step fails when authentication fails" {
  cat > "${STUB_BIN}/snyk" <<'EOF'
#!/bin/bash
echo "snyk $*" >> "$STUB_LOG"
[ "$1" = "auth" ] && exit 2
exit 0
EOF
  run_main AC_SNYK_AUTH_TOKEN=invalid
  [ "$status" -ne 0 ]
  ! grep -q "^snyk test" "$STUB_LOG"
}

@test "env AC_SNYK_ORGANIZATION missing: monitor runs without --org" {
  run_main -u AC_SNYK_ORGANIZATION AC_SNYK_MONITOR=yes
  [ "$status" -eq 0 ]
  grep -qx "snyk monitor" "$STUB_LOG"
}

@test "env AC_SNYK_ORGANIZATION empty: monitor runs without --org" {
  run_main AC_SNYK_ORGANIZATION= AC_SNYK_MONITOR=yes
  [ "$status" -eq 0 ]
  grep -qx "snyk monitor" "$STUB_LOG"
}

@test "env AC_SNYK_ADD_ARG set: argument is passed to snyk test" {
  run_main AC_SNYK_ADD_ARG=--all-projects
  [ "$status" -eq 0 ]
  grep -qx "snyk test --severity-threshold=low --all-projects" "$STUB_LOG"
}

@test "env AC_SNYK_ADD_ARG missing: no additional arguments are passed" {
  run_main -u AC_SNYK_ADD_ARG
  [ "$status" -eq 0 ]
  grep -qx "snyk test --severity-threshold=low" "$STUB_LOG"
}

@test "env AC_SNYK_ADD_ARG empty: no additional arguments are passed" {
  run_main AC_SNYK_ADD_ARG=
  [ "$status" -eq 0 ]
  grep -qx "snyk test --severity-threshold=low" "$STUB_LOG"
}

@test "env AC_SNYK_FAIL_ON_ISSUES=yes: snyk failure fails the step" {
  run_main SNYK_STUB_EXIT=1
  [ "$status" -ne 0 ]
}

@test "env AC_SNYK_FAIL_ON_ISSUES=no: snyk failure does not fail the step" {
  run_main AC_SNYK_FAIL_ON_ISSUES=no SNYK_STUB_EXIT=1
  [ "$status" -eq 0 ]
  grep -qx "snyk test --severity-threshold=low" "$STUB_LOG"
}

@test "env AC_SNYK_FAIL_ON_ISSUES missing: snyk failure does not fail the step" {
  run_main -u AC_SNYK_FAIL_ON_ISSUES SNYK_STUB_EXIT=1
  [ "$status" -eq 0 ]
  grep -qx "snyk test --severity-threshold=low" "$STUB_LOG"
}

@test "env AC_SNYK_FAIL_ON_ISSUES empty: snyk failure does not fail the step" {
  run_main AC_SNYK_FAIL_ON_ISSUES= SNYK_STUB_EXIT=1
  [ "$status" -eq 0 ]
  grep -qx "snyk test --severity-threshold=low" "$STUB_LOG"
}

# When the threshold is missing/empty the unquoted positional arguments shift,
# so the next value (AC_SNYK_CREATE_REPORT) lands in the threshold slot.
# This is the existing behaviour of the step and is kept as is.
@test "env AC_SNYK_SEVERITY_THRESHOLD missing: next positional value shifts into the threshold" {
  run_main -u AC_SNYK_SEVERITY_THRESHOLD
  [ "$status" -eq 0 ]
  grep -qx "snyk test --severity-threshold=no" "$STUB_LOG"
}

@test "env AC_SNYK_SEVERITY_THRESHOLD empty: next positional value shifts into the threshold" {
  run_main AC_SNYK_SEVERITY_THRESHOLD=
  [ "$status" -eq 0 ]
  grep -qx "snyk test --severity-threshold=no" "$STUB_LOG"
}
