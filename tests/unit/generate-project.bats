#!/usr/bin/env bats
# Tests for rootfs/usr/local/bin/generate-project.sh — project metadata generation.

load '../lib/test_helper'

setup() {
  setup_test
}

teardown() {
  teardown_test
}

@test "generate-project: writes project-metadata.toml with s3 source type" {
  run bash "${REPO_ROOT}/rootfs/usr/local/bin/generate-project.sh" "${LAYERS_DIR}"
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/project-metadata.toml" 'type = "s3"'
}

@test "generate-project: uuid has valid UUID shape" {
  run bash "${REPO_ROOT}/rootfs/usr/local/bin/generate-project.sh" "${LAYERS_DIR}"
  [ "$status" -eq 0 ]
  grep -Eq 'uuid="[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"' \
    "${LAYERS_DIR}/project-metadata.toml"
}

@test "generate-project: date is ISO-8601 UTC" {
  run bash "${REPO_ROOT}/rootfs/usr/local/bin/generate-project.sh" "${LAYERS_DIR}"
  [ "$status" -eq 0 ]
  grep -Eq 'date="[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\+00:00"' \
    "${LAYERS_DIR}/project-metadata.toml"
}

@test "generate-project: two runs produce different uuids" {
  bash "${REPO_ROOT}/rootfs/usr/local/bin/generate-project.sh" "${LAYERS_DIR}"
  local first
  first="$(grep -o 'uuid="[^"]*"' "${LAYERS_DIR}/project-metadata.toml")"
  bash "${REPO_ROOT}/rootfs/usr/local/bin/generate-project.sh" "${LAYERS_DIR}"
  local second
  second="$(grep -o 'uuid="[^"]*"' "${LAYERS_DIR}/project-metadata.toml")"
  [ "${first}" != "${second}" ]
}
