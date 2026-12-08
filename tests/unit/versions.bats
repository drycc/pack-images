#!/usr/bin/env bats
# Tests for the version-management mechanism: versions.env is the single
# source of truth, _scripts/sync-versions.sh materializes per-buildpack
# default-version files, _scripts/check-versions.sh verifies availability.

load '../lib/test_helper'

setup() {
  setup_test
}

teardown() {
  teardown_test
}

@test "versions: sync materializes every buildpack default from versions.env" {
  run bash "${REPO_ROOT}/_scripts/sync-versions.sh"
  [ "$status" -eq 0 ]
  # shellcheck source=/dev/null
  . "${REPO_ROOT}/versions.env"
  local pair lang version
  for pair in \
    "python:${PYTHON_DEFAULT_VERSION}" \
    "go:${GO_DEFAULT_VERSION}" \
    "node:${NODE_DEFAULT_VERSION}" \
    "java:${JAVA_DEFAULT_VERSION}" \
    "ruby:${RUBY_DEFAULT_VERSION}" \
    "rust:${RUST_DEFAULT_VERSION}" \
    "php:${PHP_DEFAULT_VERSION}"; do
    lang="${pair%%:*}"
    version="${pair#*:}"
    [ "$(cat "${REPO_ROOT}/buildpacks/${lang}/default-version")" = "${version}" ]
  done
  [ "$(cat "${REPO_ROOT}/buildpacks/php/default-nginx-version")" = "${NGINX_DEFAULT_VERSION}" ]
}

@test "versions: every buildpack has a default-version file after sync" {
  bash "${REPO_ROOT}/_scripts/sync-versions.sh"
  local lang
  for lang in go java node php python ruby rust; do
    [ -s "${REPO_ROOT}/buildpacks/${lang}/default-version" ]
  done
}

@test "versions: check-versions is executable and syntactically valid" {
  [ -x "${REPO_ROOT}/_scripts/check-versions.sh" ]
  run bash -n "${REPO_ROOT}/_scripts/check-versions.sh"
  [ "$status" -eq 0 ]
}