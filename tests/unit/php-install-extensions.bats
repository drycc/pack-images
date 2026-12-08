#!/usr/bin/env bats
# Tests for buildpacks/php/bin/install-extensions — builtin/pecl/urls dispatch.
# Executable (755). Requires php_layer_dir exported.

load '../lib/test_helper'

setup() {
  setup_test
  export php_layer_dir="${LAYERS_DIR}/php"
  mkdir -p "${php_layer_dir}"
}

teardown() {
  teardown_test
}

run_install() {
  run bash "${REPO_ROOT}/buildpacks/php/bin/install-extensions"
}

@test "install-extensions: builtin extensions go through configure+install" {
  printf '{"builtin":["opcache"],"pecl":[],"urls":[]}\n' > extensions.json
  run_install
  [ "$status" -eq 0 ]
  grep -q "^php-ext-configure opcache --with-php-config=${php_layer_dir}/bin/php-config$" "${STUB_LOG}"
  grep -q "^php-ext-install --ini-name ${php_layer_dir}/config/php.ini opcache INSTALL_ROOT=${php_layer_dir}$" "${STUB_LOG}"
}

@test "install-extensions: present .so files are skipped" {
  printf '{"builtin":["opcache"],"pecl":[],"urls":[]}\n' > extensions.json
  mkdir -p "${php_layer_dir}/ext"
  : > "${php_layer_dir}/ext/opcache.so"
  run_install
  [ "$status" -eq 0 ]
  ! grep -q '^php-ext-configure ' "${STUB_LOG}"
}

@test "install-extensions: pecl extensions install and enable by short name" {
  printf '{"builtin":[],"pecl":["redis-5.3.7"],"urls":[]}\n' > extensions.json
  run_install
  [ "$status" -eq 0 ]
  grep -q '^pecl install redis-5.3.7$' "${STUB_LOG}"
  grep -q "^php-ext-enable --ini-name ${php_layer_dir}/config/php.ini redis$" "${STUB_LOG}"
}

@test "install-extensions: url extensions are downloaded, built and cleaned up" {
  printf '{"builtin":[],"pecl":[],"urls":["https://pecl.example/x/apcu-5.1.21.tgz"]}\n' > extensions.json
  mkdir -p "${TEST_TMP_DIR}/fixture/apcu-5.1.21"
  printf '# fake ext\n' > "${TEST_TMP_DIR}/fixture/apcu-5.1.21/config.m4"
  tar -cf "${TEST_TMP_DIR}/apcu.tgz" -C "${TEST_TMP_DIR}/fixture" apcu-5.1.21
  export STUB_CURL_FIXTURE="${TEST_TMP_DIR}/apcu.tgz"
  run_install
  [ "$status" -eq 0 ]
  grep -q '^curl -fsSL https://pecl.example/x/apcu-5.1.21.tgz -o /tmp/apcu-5.1.21.tgz$' "${STUB_LOG}"
  grep -q "^php-ext-configure ${php_layer_dir}/tmp " "${STUB_LOG}"
  [ ! -e /tmp/apcu-5.1.21.tgz ]
  [ ! -d "${php_layer_dir}/tmp" ]
}
