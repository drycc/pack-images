#!/usr/bin/env bats
# Tests for buildpacks/go/bin/build.

load '../lib/test_helper'

setup() {
  setup_test
  printf 'module e2e\n\ngo 1.21\n' > go.mod
  printf 'package main\n' > main.go
  printf 'web: ./target/bin/sample-app\n' > Procfile
  cat > "${TEST_TMP_DIR}/plan.toml" <<EOL
[[entries]]
name = "go"

  [entries.metadata]
  version = "1.21"
EOL
}

teardown() {
  teardown_test
}

run_build() {
  run bash "${REPO_ROOT}/buildpacks/go/bin/build" \
    "${LAYERS_DIR}" "" "${TEST_TMP_DIR}/plan.toml"
}

@test "go build: vendors modules and builds the app binary" {
  run_build
  [ "$status" -eq 0 ]
  grep -q '^go mod vendor$' "${STUB_LOG}"
  grep -q "^go build -o ${LAYERS_DIR}/target/bin/sample-app -v .$" "${STUB_LOG}"
}

@test "go build: source copy is cleaned up" {
  run_build
  [ "$status" -eq 0 ]
  [ ! -e "${LAYERS_DIR}/target/source" ]
}

@test "go build: target layer is cached and launchable" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/target.toml" 'cache = true'
  assert_file_contains "${LAYERS_DIR}/target.toml" 'launch = true'
}

@test "go build: target bin dir is exported on PATH" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/target/profile.d/target.sh" "export PATH=\"${LAYERS_DIR}/target/bin"
}

@test "go build: stack layer is build-only" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/go.toml" 'launch = false'
}

@test "go build: hands off to generate-launch" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'type = "web"'
}
