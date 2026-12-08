#!/usr/bin/env bats
# Tests for buildpacks/ruby/bin/build.

load '../lib/test_helper'

setup() {
  setup_test
  printf "source 'https://rubygems.org'\ngem 'rack'\n" > Gemfile
  printf 'GEM\n  specs:\n    rack (3.0)\n' > Gemfile.lock
  printf '[[processes]]\n  type = "web"\n' > launch.toml
  cat > "${TEST_TMP_DIR}/plan.toml" <<EOL
[[entries]]
name = "ruby"

  [entries.metadata]
  version = "3.2"
EOL
}

teardown() {
  teardown_test
}

run_build() {
  run bash "${REPO_ROOT}/buildpacks/ruby/bin/build" \
    "${LAYERS_DIR}" "" "${TEST_TMP_DIR}/plan.toml"
}

@test "ruby build: configures bundler and installs gems" {
  run_build
  [ "$status" -eq 0 ]
  grep -q '^bundle config --local path ' "${STUB_LOG}"
  grep -q '^bundle config --local bin ' "${STUB_LOG}"
  grep -q '^bundle install$' "${STUB_LOG}"
}

@test "ruby build: Gemfile.lock checksum hit reuses gems" {
  local checksum
  checksum="$(sha256sum Gemfile.lock | cut -d ' ' -f 1)"
  printf '[metadata]\nversion = "%s"\n' "${checksum}" > "${LAYERS_DIR}/bundler.toml"
  run_build
  [ "$status" -eq 0 ]
  [[ "${output}" == *"Reusing gems"* ]]
  ! grep -q '^bundle install$' "${STUB_LOG}"
}

@test "ruby build: scanelp feeds the auto-deps layer" {
  export STUB_SCANELP_DEPS="libc6"
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/base/deps/.auto-deps" "libc6"
  [ -d "${LAYERS_DIR}/auto-deps" ]
}

@test "ruby build: bundle config points at the bundler layer" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/bundler/profile.d/bundle.sh" "export BUNDLE_APP_CONFIG=${LAYERS_DIR}/bundler"
}

@test "ruby build: layer metadata records the Gemfile.lock checksum" {
  run_build
  [ "$status" -eq 0 ]
  local checksum
  checksum="$(sha256sum Gemfile.lock | cut -d ' ' -f 1)"
  assert_file_contains "${LAYERS_DIR}/bundler.toml" "version = \"${checksum}\""
  assert_file_contains "${LAYERS_DIR}/bundler.toml" 'launch = true'
}
