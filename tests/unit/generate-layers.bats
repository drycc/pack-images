#!/usr/bin/env bats
# Tests for rootfs/usr/local/bin/generate-layers.sh — base/deps/stack layer
# generation and checksum-based caching. Script is mode 644 (sourced in
# production), so tests invoke it via bash.

load '../lib/test_helper'

setup() {
  setup_test
}

teardown() {
  teardown_test
}

# run_layers <snippet>: source generate-layers.sh then eval snippet
run_layers() {
  local snippet="$1"
  run bash -c "source '${REPO_ROOT}/rootfs/usr/local/bin/generate-layers.sh' '${LAYERS_DIR}'; ${snippet}"
}

@test "generate-layers: sourcing triggers apt-update" {
  run_layers "true"
  [ "$status" -eq 0 ]
  assert_stub_called "apt-get"
}

@test "generate-layers: base layer launcher keeps the platform-api placeholder" {
  run_layers "true"
  assert_file_contains "${LAYERS_DIR}/base/bin/launcher" 'export CNB_PLATFORM_API={{CNB_PLATFORM_API}}'
  assert_file_contains "${LAYERS_DIR}/base/bin/launcher" 'exec tini -g -- /cnb/lifecycle/launcher'
  [ -x "${LAYERS_DIR}/base/bin/launcher" ]
}

@test "generate-layers: .build-deps and .run-deps are copied into the base layer" {
  printf 'zlib1g\n' > .build-deps
  printf 'libssl3\n' > .run-deps
  run_layers "true"
  assert_file_contains "${LAYERS_DIR}/base/deps/.build-deps" 'zlib1g'
  assert_file_contains "${LAYERS_DIR}/base/deps/.run-deps" 'libssl3'
}

@test "generate-layers: base layer links /opt/drycc and marks launch" {
  run_layers "true"
  [ "$(readlink /opt/drycc)" = "${LAYERS_DIR}" ]
  assert_file_contains "${LAYERS_DIR}/base.toml" 'launch = true'
}

@test "generate-layers: deps layer is reused when checksum matches" {
  mkdir -p "${LAYERS_DIR}/base/deps" "${LAYERS_DIR}/build-deps/profile.d"
  printf 'zlib1g\n' > "${LAYERS_DIR}/base/deps/.build-deps"
  local checksum
  checksum="$(sha256sum "${LAYERS_DIR}/base/deps/.build-deps" | cut -d ' ' -f 1)"
  touch "${LAYERS_DIR}/build-deps/profile.d/deps.sh"
  cat > "${LAYERS_DIR}/build-deps.toml" <<EOL
[types]
cache = true
build = true
launch = false

[metadata]
version = "${checksum}"
EOL
  run_layers "generate_deps_layer build-deps"
  [ "$status" -eq 0 ]
  [[ "${output}" == *"Reusing deps layer"* ]]
  ! grep -q 'apt-get .* install' "${STUB_LOG}"
  assert_file_contains "${LAYERS_DIR}/build-deps.toml" "${checksum}"
}

@test "generate-layers: deps layer is rebuilt when checksum differs" {
  mkdir -p "${LAYERS_DIR}/base/deps" "${LAYERS_DIR}/build-deps"
  printf 'zlib1g\n' > "${LAYERS_DIR}/base/deps/.build-deps"
  printf 'stale\n' > "${LAYERS_DIR}/build-deps/stale-marker"
  printf 'stale\n' > "${LAYERS_DIR}/build-deps.toml"
  local checksum
  checksum="$(sha256sum "${LAYERS_DIR}/base/deps/.build-deps" | cut -d ' ' -f 1)"
  run_layers "generate_deps_layer build-deps"
  [ "$status" -eq 0 ]
  assert_stub_called "apt-get"
  grep -q 'apt-get .* install --print-uris' "${STUB_LOG}"
  [ ! -e "${LAYERS_DIR}/build-deps/stale-marker" ]
  assert_file_contains "${LAYERS_DIR}/build-deps.toml" "version = \"${checksum}\""
}

@test "generate-layers: empty deps file skips the layer" {
  mkdir -p "${LAYERS_DIR}/base/deps"
  : > "${LAYERS_DIR}/base/deps/.build-deps"
  run_layers "generate_deps_layer build-deps"
  [ "$status" -eq 0 ]
  [[ "${output}" == *"Skip generate build-deps layer"* ]]
  [ ! -d "${LAYERS_DIR}/build-deps" ]
}

@test "generate-layers: build-deps launches false, run-deps launches true" {
  mkdir -p "${LAYERS_DIR}/base/deps"
  printf 'zlib1g\n' > "${LAYERS_DIR}/base/deps/.build-deps"
  printf 'zlib1g\n' > "${LAYERS_DIR}/base/deps/.run-deps"
  run_layers "generate_deps_layer build-deps; generate_deps_layer run-deps"
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/build-deps.toml" 'launch = false'
  assert_file_contains "${LAYERS_DIR}/run-deps.toml" 'launch = true'
}

@test "generate-layers: rebuilt deps get include/pkgconfig profile" {
  mkdir -p "${LAYERS_DIR}/base/deps"
  printf 'zlib1g\n' > "${LAYERS_DIR}/base/deps/.build-deps"
  local triplet
  triplet="$(uname -m)-linux-gnu"
  run_layers "generate_deps_layer build-deps"
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/build-deps/profile.d/deps.sh" 'C_INCLUDE_PATH'
  assert_file_contains "${LAYERS_DIR}/build-deps/profile.d/deps.sh" "${triplet}/pkg-config"
  [ -f "${LAYERS_DIR}/build-deps/etc/ld.so.conf.d/deps.conf" ]
}

@test "generate-stack: missing version downloads and stamps launch=true" {
  cat > "${TEST_TMP_DIR}/plan.toml" <<EOL
[[entries]]
name = "python"

  [entries.metadata]
  version = "3.12"
EOL
  run_layers "generate_stack_layer python '${TEST_TMP_DIR}/plan.toml' true"
  [ "$status" -eq 0 ]
  assert_stub_called "install-stack python 3.12"
  [ -f "${LAYERS_DIR}/python/.installed" ]
  assert_file_contains "${LAYERS_DIR}/python.toml" 'version = "3.12"'
  assert_file_contains "${LAYERS_DIR}/python.toml" 'launch = true'
}

@test "generate-stack: matching cached version is reused" {
  cat > "${TEST_TMP_DIR}/plan.toml" <<EOL
[[entries]]
name = "python"

  [entries.metadata]
  version = "3.12"
EOL
  cat > "${LAYERS_DIR}/python.toml" <<EOL
[types]
cache = true
build = true
launch = true

[metadata]
version = "3.12"
EOL
  run_layers "generate_stack_layer python '${TEST_TMP_DIR}/plan.toml' true"
  [ "$status" -eq 0 ]
  [[ "${output}" == *"Reusing python 3.12"* ]]
  ! assert_stub_called "install-stack"
}

@test "generate-stack: launch=false is written for build-only stacks" {
  cat > "${TEST_TMP_DIR}/plan.toml" <<EOL
[[entries]]
name = "rust"

  [entries.metadata]
  version = "1.75"
EOL
  run_layers "generate_stack_layer rust '${TEST_TMP_DIR}/plan.toml' false"
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/rust.toml" 'launch = false'
}

@test "generate-stack: missing arguments fail hard" {
  # bash's ${1:?} exits 127 (not 1) in a non-interactive shell.
  run -127 bash -c "source '${REPO_ROOT}/rootfs/usr/local/bin/generate-layers.sh' '${LAYERS_DIR}'; generate_stack_layer"
}
