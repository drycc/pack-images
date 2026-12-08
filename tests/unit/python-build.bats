#!/usr/bin/env bats
# Tests for buildpacks/python/bin/build — pip config wiring, requirements
# caching and layer hand-off. Build is executable (755).

load '../lib/test_helper'

setup() {
  setup_test
  printf 'flask==2.0.1\n' > requirements.txt
  printf '[[processes]]\n  type = "web"\n' > launch.toml
  cat > "${TEST_TMP_DIR}/plan.toml" <<EOL
[[entries]]
name = "python"

  [entries.metadata]
  version = "3.12"
EOL
}

teardown() {
  teardown_test
}

# run_build: runs the python buildpack build with the common fixture set
run_build() {
  run bash "${REPO_ROOT}/buildpacks/python/bin/build" \
    "${LAYERS_DIR}" "" "${TEST_TMP_DIR}/plan.toml"
}

@test "python build: PIP_EXTRA_INDEX_URL goes to extra-index-url" {
  export PIP_INDEX_URL="http://a" PIP_EXTRA_INDEX_URL="http://b"
  run_build
  [ "$status" -eq 0 ]
  grep -q 'python -m pip config set global.extra-index-url http://b' "${STUB_LOG}"
}

@test "python build: pip.sh profile carries both index urls" {
  export PIP_INDEX_URL="http://a" PIP_EXTRA_INDEX_URL="http://b"
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/python/profile.d/pip.sh" 'config set global.index-url "http://a"'
  assert_file_contains "${LAYERS_DIR}/python/profile.d/pip.sh" 'config set global.extra-index-url "http://b"'
}

@test "python build: no pip env, no pip.sh" {
  unset PIP_INDEX_URL PIP_EXTRA_INDEX_URL
  run_build
  [ "$status" -eq 0 ]
  [ ! -e "${LAYERS_DIR}/python/profile.d/pip.sh" ]
}

@test "python build: requirements reused when checksum matches" {
  local checksum
  checksum="$(sha256sum requirements.txt | cut -d ' ' -f 1)"
  cat > "${LAYERS_DIR}/requirements.toml" <<EOL
[types]
cache = true
build = true
launch = true

[metadata]
version = "${checksum}"
EOL
  run_build
  [ "$status" -eq 0 ]
  [[ "${output}" == *"Reusing requirements"* ]]
  ! grep -q 'python -m pip install' "${STUB_LOG}"
  [ -f "${LAYERS_DIR}/requirements.toml" ]
}

@test "python build: changed requirements reinstall and feed auto-deps" {
  export STUB_SCANELP_DEPS="libc6"
  printf 'stale\n' > "${LAYERS_DIR}/requirements.toml"
  run_build
  [ "$status" -eq 0 ]
  grep -q 'python -m pip install -r requirements.txt' "${STUB_LOG}"
  assert_stub_called "scanelp"
  assert_file_contains "${LAYERS_DIR}/base/deps/.auto-deps" "libc6"
  [ -d "${LAYERS_DIR}/auto-deps" ]
}

@test "python build: installs the python stack and sources init-stack" {
  run_build
  [ "$status" -eq 0 ]
  assert_stub_called "install-stack python 3.12"
  assert_stub_called "init-stack"
}

@test "python build: generates project metadata" {
  run_build
  [ "$status" -eq 0 ]
  [ -f "${LAYERS_DIR}/project-metadata.toml" ]
}

@test "python build: hands off to generate-launch" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'type = "web"'
}

@test "python build: without Procfile and launch.toml fails" {
  rm launch.toml
  run_build
  [ "$status" -eq 1 ]
}
