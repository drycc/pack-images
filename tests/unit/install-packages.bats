#!/usr/bin/env bats
# Tests for rootfs/usr/local/bin/install-packages — the buildpack-time deb
# installer. Executable (755); requires LAYERS_DIR, STACK_NAME, BASE_LAYER.

load '../lib/test_helper'

setup() {
  setup_test
}

teardown() {
  teardown_test
}

@test "install-packages: deduplicates and sorts into the stack deps file" {
  export LAYERS_DIR STACK_NAME="teststack"
  export BASE_LAYER="${LAYERS_DIR}/base"
  mkdir -p "${BASE_LAYER}/deps"
  run "${REPO_ROOT}/rootfs/usr/local/bin/install-packages" zlib1g git zlib1g
  [ "$status" -eq 0 ]
  assert_file_contains "${BASE_LAYER}/deps/.teststack-deps" "git"
  assert_file_contains "${BASE_LAYER}/deps/.teststack-deps" "zlib1g"
  [ "$(grep -c . "${BASE_LAYER}/deps/.teststack-deps")" -eq 2 ]
  [ "$(head -1 "${BASE_LAYER}/deps/.teststack-deps")" = "git" ]
}

@test "install-packages: missing LAYERS_DIR or STACK_NAME fails" {
  # bash -c is required: `bash "<string>"` looks for a file with that name.
  # ${VAR:?} on an unset variable exits 1 (unlike ${1:?}, which exits 127).
  run bash -c "unset LAYERS_DIR STACK_NAME BASE_LAYER; '${REPO_ROOT}/rootfs/usr/local/bin/install-packages' zlib1g"
  [ "$status" -eq 1 ]
  [[ "${output}" == *"LAYERS_DIR is required"* ]]
}

@test "install-packages: non-empty deps trigger apt install" {
  export LAYERS_DIR STACK_NAME="teststack"
  export BASE_LAYER="${LAYERS_DIR}/base"
  mkdir -p "${BASE_LAYER}/deps"
  run "${REPO_ROOT}/rootfs/usr/local/bin/install-packages" zlib1g
  [ "$status" -eq 0 ]
  grep -q 'apt-get .* install --print-uris' "${STUB_LOG}"
  [ -d "${LAYERS_DIR}/teststack-deps" ]
}

@test "install-packages: honors .sources-list via generate-layers" {
  export LAYERS_DIR STACK_NAME="teststack"
  export BASE_LAYER="${LAYERS_DIR}/base"
  mkdir -p "${BASE_LAYER}/deps"
  touch .sources-list
  run "${REPO_ROOT}/rootfs/usr/local/bin/install-packages" zlib1g
  [ "$status" -eq 0 ]
  assert_file_contains "${STUB_LOG}" "sourcelist=${APP_DIR}/.sources-list"
}
