#!/usr/bin/env bats
# Tests for buildpacks/php/bin/build — dual stack install, extensions and
# composer caching, nginx config wiring. Executable (755).

load '../lib/test_helper'

setup() {
  setup_test
  printf '{}\n' > composer.json
  printf '{"builtin":["opcache"],"pecl":[],"urls":[]}\n' > extensions.json
  printf '[[processes]]\n  type = "web"\n' > launch.toml
  cat > "${TEST_TMP_DIR}/plan.toml" <<EOL
[[entries]]
name = "php"

  [entries.metadata]
  version = "8.2"

[[entries]]
name = "nginx"

  [entries.metadata]
  version = "1.25.1"
EOL
}

teardown() {
  teardown_test
}

run_build() {
  run bash "${REPO_ROOT}/buildpacks/php/bin/build" \
    "${LAYERS_DIR}" "" "${TEST_TMP_DIR}/plan.toml"
}

@test "php build: installs both php and nginx stacks" {
  run_build
  [ "$status" -eq 0 ]
  assert_stub_called "install-stack php 8.2"
  assert_stub_called "install-stack nginx 1.25.1"
}

@test "php build: both stack layers are launchable" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/php.toml" 'launch = true'
  assert_file_contains "${LAYERS_DIR}/nginx.toml" 'launch = true'
}

@test "php build: extensions.json checksum hit skips extension install" {
  local checksum
  checksum="$(sha256sum extensions.json | cut -d ' ' -f 1)"
  printf '[metadata]\nversion = "%s"\n' "${checksum}" > "${LAYERS_DIR}/extensions.toml"
  run_build
  [ "$status" -eq 0 ]
  # pecl config-set (L45-46) runs unconditionally; only real extension
  # installs are gated by the extensions.json checksum
  ! grep -qE '^(php-ext-|pecl install)' "${STUB_LOG}"
}

@test "php build: stale extensions checksum runs install-extensions" {
  printf 'stale\n' > "${LAYERS_DIR}/extensions.toml"
  run_build
  [ "$status" -eq 0 ]
  grep -q '^php-ext-configure ' "${STUB_LOG}" || grep -q '^pecl install ' "${STUB_LOG}"
}

@test "php build: composer layer installed and profiled" {
  run_build
  [ "$status" -eq 0 ]
  grep -q '^composer install$' "${STUB_LOG}"
  assert_file_contains "${LAYERS_DIR}/composer/profile.d/composer.sh" "COMPOSER_HOME=${LAYERS_DIR}/composer"
  assert_file_contains "${LAYERS_DIR}/composer/profile.d/composer.sh" "COMPOSER_VENDOR_DIR=${LAYERS_DIR}/composer/vendor"
  local checksum
  checksum="$(sha256sum composer.json | cut -d ' ' -f 1)"
  assert_file_contains "${LAYERS_DIR}/composer.toml" "version = \"${checksum}\""
}

@test "php build: composer checksum hit skips composer install" {
  local checksum
  checksum="$(sha256sum composer.json | cut -d ' ' -f 1)"
  printf '[metadata]\nversion = "%s"\n' "${checksum}" > "${LAYERS_DIR}/composer.toml"
  run_build
  [ "$status" -eq 0 ]
  ! grep -q '^composer install$' "${STUB_LOG}"
}

@test "php build: nginx conf is wired into the nginx layer" {
  run_build
  [ "$status" -eq 0 ]
  [ -f "${LAYERS_DIR}/nginx/nginx-php.conf.tpl" ]
}

@test "php build: php-nginx-fpm starter is generated executable" {
  run_build
  [ "$status" -eq 0 ]
  local starter="${LAYERS_DIR}/php/bin/php-nginx-fpm"
  [ -x "${starter}" ]
  assert_file_contains "${starter}" '@ROOT@'
  assert_file_contains "${starter}" '@PORT@'
  assert_file_contains "${starter}" 'php-fpm'
  assert_file_contains "${starter}" 'nginx'
}

@test "php build: hands off to generate-launch" {
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'type = "web"'
}
