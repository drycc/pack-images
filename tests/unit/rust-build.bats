#!/usr/bin/env bats
# Tests for buildpacks/rust/bin/build.

load '../lib/test_helper'

setup() {
  setup_test
  printf '[package]\nname = "e2e"\nversion = "0.1.0"\n' > Cargo.toml
  printf '[[processes]]\n  type = "web"\n' > launch.toml
  cat > "${TEST_TMP_DIR}/plan.toml" <<EOL
[[entries]]
name = "rust"

  [entries.metadata]
  version = "1.75"
EOL
}

teardown() {
  teardown_test
}

run_build() {
  run bash "${REPO_ROOT}/buildpacks/rust/bin/build" \
    "${LAYERS_DIR}" "" "${TEST_TMP_DIR}/plan.toml"
}

@test "rust build: cargo builds in release mode with the cargo layer home" {
  run_build
  [ "$status" -eq 0 ]
  grep -q '^cargo build --release$' "${STUB_LOG}"
  grep -q "^cargo CARGO_HOME=${LAYERS_DIR}/cargo$" "${STUB_LOG}"
}

@test "rust build: built binaries are collected into the target layer" {
  run_build
  [ "$status" -eq 0 ]
  [ -x "${LAYERS_DIR}/target/release/e2e-bin" ]
}

@test "rust build: layer flags for cargo and target" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/cargo.toml" 'launch = false'
  assert_file_contains "${LAYERS_DIR}/target.toml" 'launch = true'
}

@test "rust build: .cargo/config lands in the rust layer" {
  mkdir -p .cargo
  printf '[build]\n' > .cargo/config
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/rust/config" '[build]'
}

@test "rust build: target profile copies artifacts at runtime" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/target/profile.d/copy_target.sh" 'INIT_STACK'
  assert_file_contains "${LAYERS_DIR}/target/profile.d/copy_target.sh" 'cp -rf'
}
