#!/usr/bin/env bats
# Tests for rootfs/usr/local/bin/update-alternatives — the --install to ln -s
# shim. Executable (755); the real /usr/bin/update-alternatives exists in the
# test container (dpkg is installed).

load '../lib/test_helper'

setup() {
  setup_test
}

teardown() {
  teardown_test
}

@test "update-alternatives: --install falls back to ln -s" {
  mkdir -p "${TEST_TMP_DIR}/bin"
  printf '#!/bin/sh\n' > "${TEST_TMP_DIR}/bin/real"
  local link="${TEST_TMP_DIR}/bin/foo"
  run "${REPO_ROOT}/rootfs/usr/local/bin/update-alternatives" --install \
    "${link}" foo "${TEST_TMP_DIR}/bin/real" 100
  [ "$status" -eq 0 ]
  [ "$(readlink "${link}")" = "${TEST_TMP_DIR}/bin/real" ]
}

@test "update-alternatives: failed ln is passed through" {
  # link's parent is an existing regular file, so ln -s fails and the real
  # update-alternatives runs and errors on the bogus link.
  printf 'not-a-dir\n' > "${TEST_TMP_DIR}/blocker"
  run "${REPO_ROOT}/rootfs/usr/local/bin/update-alternatives" --install \
    "${TEST_TMP_DIR}/blocker/foo" foo /bin/false 100
  [ "$status" -ne 0 ]
  [ -n "${output}" ]
}

@test "update-alternatives: non-install subcommands pass through" {
  # passthrough reaches the real /usr/bin/update-alternatives, which exits
  # non-zero with "no alternatives for ..." for an unknown name.
  run "${REPO_ROOT}/rootfs/usr/local/bin/update-alternatives" --display no-such-alt-xyz
  [ "$status" -ne 0 ]
  [[ "${output}" == *"no alternatives for no-such-alt-xyz"* ]]
}
