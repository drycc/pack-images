#!/usr/bin/env bash
# Shared helpers for bats tests. Load with: load '../lib/test_helper'

bats_require_minimum_version 1.5.0

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

setup_test() {
  TEST_TMP_DIR="$(mktemp -d)"
  APP_DIR="${TEST_TMP_DIR}/app"
  LAYERS_DIR="${TEST_TMP_DIR}/layers"
  mkdir -p "${APP_DIR}" "${LAYERS_DIR}"
  export STUB_LOG="${TEST_TMP_DIR}/stub.log"
  : >"${STUB_LOG}"
  export PATH="${REPO_ROOT}/tests/stub:${REPO_ROOT}/rootfs/usr/local/bin:${PATH}"
  cd "${APP_DIR}" || exit 1
}

teardown_test() {
  [ -n "${TEST_TMP_DIR:-}" ] && rm -rf "${TEST_TMP_DIR}"
}

# assert_stub_called "apt-get -o debug" -> greps STUB_LOG for a line starting with it
assert_stub_called() {
  local pattern="$1"
  grep -q "^${pattern}" "${STUB_LOG}"
}

assert_file_contains() {
  local file="$1" pattern="$2"
  # -F: patterns are literal text (launch.toml assertions contain [ ] characters)
  grep -qF -- "${pattern}" "${file}"
}
