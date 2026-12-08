#!/usr/bin/env bats

load '../lib/test_helper'

setup() {
  setup_test
}

teardown() {
  teardown_test
}

@test "lifecycle ci: make lifecycle builds the native image name" {
  run make -C "${REPO_ROOT}" -n lifecycle \
    CODENAME=trixie DEV_REGISTRY=registry.example.com DRYCC_REGISTRY=registry.example.com PLATFORM=linux ARCH=amd64
  [ "$status" -eq 0 ]
  [[ "$output" == *"DEV_REGISTRY=registry.example.com"* ]]
  [[ "$output" == *"CODENAME=trixie"* ]]
  [[ "$output" == *"bash _scripts/build-lifecycle.sh"* ]]
  [[ "$output" == *"LIFECYCLE_IMAGE=registry.example.com/drycc/lifecycle:trixie-linux-amd64"* ]]
}

@test "lifecycle ci: publish-lifecycle pushes the same native image" {
  run make -C "${REPO_ROOT}" -n publish-lifecycle \
    CODENAME=trixie DEV_REGISTRY=registry.example.com DRYCC_REGISTRY=registry.example.com PLATFORM=linux ARCH=arm64
  [ "$status" -eq 0 ]
  [[ "$output" == *"bash _scripts/build-lifecycle.sh"* ]]
  [[ "$output" == *"podman push registry.example.com/drycc/lifecycle:trixie-linux-arm64"* ]]
}

@test "lifecycle ci: dockerfile receives base registry and codename as build args" {
  local file="${REPO_ROOT}/Dockerfile.lifecycle"
  assert_file_contains "$file" "ARG DEV_REGISTRY"
  assert_file_contains "$file" "ARG CODENAME"
  assert_file_contains "$file" 'FROM ${DEV_REGISTRY}/drycc/base:${CODENAME}'
}

@test "lifecycle ci: Makefile has no hardcoded development registry fallback" {
  run grep -n 'DEV_REGISTRY.*registry\.drycc\.cc' "${REPO_ROOT}/Makefile"
  [ "$status" -ne 0 ]
}

@test "lifecycle ci: native pipeline builds both architectures after tests" {
  local file="${REPO_ROOT}/.woodpecker/build-linux-lifecycle.yml"
  [ -f "$file" ] || return 1
  assert_file_contains "$file" "- linux/amd64"
  assert_file_contains "$file" "- linux/arm64"
  assert_file_contains "$file" "make publish-lifecycle"
  assert_file_contains "$file" "depends_on:"
  assert_file_contains "$file" "- name: test-linux"
  assert_file_contains "$file" "optional: true"
}

@test "lifecycle ci: manifest maps both native images to their platforms" {
  local file="${REPO_ROOT}/.woodpecker/manifest-lifecycle.tmpl"
  [ -f "$file" ] || return 1
  assert_file_contains "$file" "image: {{registry}}/drycc/lifecycle:{{codename}}"
  assert_file_contains "$file" "image: {{registry}}/drycc/lifecycle:{{codename}}-linux-amd64"
  assert_file_contains "$file" "image: {{registry}}/drycc/lifecycle:{{codename}}-linux-arm64"
  [ "$(grep -c 'architecture: amd64' "$file")" -eq 1 ]
  [ "$(grep -c 'architecture: arm64' "$file")" -eq 1 ]
  [ "$(grep -c 'os: linux' "$file")" -eq 2 ]
}

@test "lifecycle ci: manifest pipeline substitutes registry and codename after native builds" {
  local file="${REPO_ROOT}/.woodpecker/manifest-lifecycle.yml"
  [ -f "$file" ] || return 1
  assert_file_contains "$file" 's#{{registry}}#$${DRYCC_REGISTRY}#g'
  assert_file_contains "$file" 's/{{codename}}/$${CODENAME}/g'
  assert_file_contains "$file" "PLUGIN_SPEC=.woodpecker/manifest-lifecycle.tmpl"
  assert_file_contains "$file" "depends_on:"
  assert_file_contains "$file" "- build-linux-lifecycle"
}
