#!/usr/bin/env bats
# Tests for buildpacks/*/bin/detect — black-box, marker files + build plan output.

load '../lib/test_helper'

setup() {
  setup_test
}

teardown() {
  teardown_test
}

# run_detect <lang> <plan_path>
run_detect() {
  local lang="$1" plan="$2"
  run "${REPO_ROOT}/buildpacks/${lang}/bin/detect" "" "${plan}"
}

# default_version <lang>: the synced default from versions.env
default_version() {
  cat "${REPO_ROOT}/buildpacks/$1/default-version"
}

default_nginx_version() {
  cat "${REPO_ROOT}/buildpacks/php/default-nginx-version"
}

@test "detect python: requirements.txt matches with default version" {
  touch requirements.txt
  run_detect python "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'name = "python"'
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" "version = \"$(default_version python)\""
}

@test "detect python: setup.py matches" {
  touch setup.py
  run_detect python "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'name = "python"'
}

@test "detect python: .python-version overrides and strips python- prefix" {
  printf 'python- 3.12 \n' > .python-version
  run_detect python "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'version = "3.12"'
}

@test "detect python: no marker files exits 100" {
  run_detect python "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 100 ]
  [ ! -s "${TEST_TMP_DIR}/plan.toml" ]
}

@test "detect go: go.mod version parsed, locking tr charset quirk" {
  printf 'module e2e\n\ngo 1.21\n' > go.mod
  run_detect go "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'version = "1.21"'
}

@test "detect go: no go.mod exits 100" {
  run_detect go "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 100 ]
  [ ! -s "${TEST_TMP_DIR}/plan.toml" ]
}

@test "detect go: appends to an existing build plan" {
  printf '[[provides]]\nname = "preexisting"\n' > "${TEST_TMP_DIR}/plan.toml"
  printf 'module e2e\n\ngo 1.21\n' > go.mod
  run_detect go "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'name = "preexisting"'
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'name = "go"'
}

@test "detect node: package.json matches with default version" {
  echo '{}' > package.json
  run_detect node "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" "version = \"$(default_version node)\""
}

@test "detect node: .node-version strips node- prefix" {
  printf 'node-20\n' > .node-version
  run_detect node "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'version = "20"'
}

@test "detect node: no marker files exits 100" {
  run_detect node "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 100 ]
  [ ! -s "${TEST_TMP_DIR}/plan.toml" ]
}

@test "detect java: pom.xml matches with default version" {
  touch pom.xml
  run_detect java "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" "version = \"$(default_version java)\""
}

@test "detect java: .java-version overrides" {
  printf '21\n' > .java-version
  touch pom.xml
  run_detect java "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'version = "21"'
}

@test "detect java: no pom.xml and no gradlew exits 100" {
  run_detect java "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 100 ]
  [ ! -s "${TEST_TMP_DIR}/plan.toml" ]
}

@test "detect php: composer.json matches php and nginx default versions" {
  echo '{}' > composer.json
  run_detect php "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'name = "php"'
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" "version = \"$(default_version php)\""
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'name = "nginx"'
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" "version = \"$(default_nginx_version)\""
}

@test "detect php: .php-version and .nginx-version override" {
  printf '8.3\n' > .php-version
  printf '1.25.3\n' > .nginx-version
  touch index.php
  run_detect php "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'version = "8.3"'
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'version = "1.25.3"'
}

@test "detect php: no marker files exits 100" {
  run_detect php "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 100 ]
  [ ! -s "${TEST_TMP_DIR}/plan.toml" ]
}

@test "detect ruby: Gemfile matches with default version" {
  touch Gemfile
  run_detect ruby "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" "version = \"$(default_version ruby)\""
}

@test "detect ruby: .ruby-version overrides" {
  printf '3.3\n' > .ruby-version
  touch Gemfile
  run_detect ruby "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'version = "3.3"'
}

@test "detect ruby: no Gemfile exits 100" {
  run_detect ruby "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 100 ]
  [ ! -s "${TEST_TMP_DIR}/plan.toml" ]
}

@test "detect rust: Cargo.toml matches with default version" {
  touch Cargo.toml
  run_detect rust "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" "version = \"$(default_version rust)\""
}

@test "detect rust: .rust-version overrides" {
  printf '1.75\n' > .rust-version
  touch Cargo.toml
  run_detect rust "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'version = "1.75"'
}

@test "detect rust: no marker files exits 100" {
  run_detect rust "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 100 ]
  [ ! -s "${TEST_TMP_DIR}/plan.toml" ]
}
