#!/usr/bin/env bats
# Tests for buildpacks/node/bin/build.

load '../lib/test_helper'

setup() {
  setup_test
  printf '{\n  "name": "e2e",\n  "version": "1.0.0"\n}\n' > package.json
  printf '[[processes]]\n  type = "web"\n' > launch.toml
  cat > "${TEST_TMP_DIR}/plan.toml" <<EOL
[[entries]]
name = "node"

  [entries.metadata]
  version = "18"
EOL
}

teardown() {
  teardown_test
}

run_build() {
  run bash "${REPO_ROOT}/buildpacks/node/bin/build" \
    "${LAYERS_DIR}" "" "${TEST_TMP_DIR}/plan.toml"
}

@test "node build: installs node_modules inside the layer" {
  run_build
  [ "$status" -eq 0 ]
  grep -q '^npm install$' "${STUB_LOG}"
  [ -f "${LAYERS_DIR}/node_modules/package.json" ]
}

@test "node build: package.json checksum hit reuses the layer" {
  local checksum
  checksum="$(sha256sum package.json | cut -d ' ' -f 1)"
  printf '[metadata]\nversion = "%s"\n' "${checksum}" > "${LAYERS_DIR}/node_modules.toml"
  run_build
  [ "$status" -eq 0 ]
  [[ "${output}" == *"Reusing package.json"* ]]
  ! grep -q '^npm install$' "${STUB_LOG}"
}

@test "node build: scripts.build triggers npm run build" {
  printf '{\n  "name": "e2e",\n  "scripts": {"build": "webpack"}\n}\n' > package.json
  run_build
  [ "$status" -eq 0 ]
  grep -q '^npm run build$' "${STUB_LOG}"
}

@test "node build: without scripts.build no npm run happens" {
  run_build
  [ "$status" -eq 0 ]
  ! grep -q '^npm run build$' "${STUB_LOG}"
}

@test "node build: copy_node_modules profile runs at runtime only" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/node_modules/profile.d/copy_node_modules.sh" 'INIT_STACK'
  assert_file_contains "${LAYERS_DIR}/node_modules/profile.d/copy_node_modules.sh" 'cp -rf'
}

@test "node build: layer metadata records the package.json checksum" {
  run_build
  [ "$status" -eq 0 ]
  local checksum
  checksum="$(sha256sum package.json | cut -d ' ' -f 1)"
  assert_file_contains "${LAYERS_DIR}/node_modules.toml" "version = \"${checksum}\""
}
