#!/usr/bin/env bats
# Tests for rootfs/usr/local/bin/generate-launch.sh — Procfile/launch.toml handling.

load '../lib/test_helper'

setup() {
  setup_test
}

teardown() {
  teardown_test
}

@test "generate-launch: Procfile web process becomes launch.toml process entry" {
  printf 'web: python -m server\n' > Procfile
  run "${REPO_ROOT}/rootfs/usr/local/bin/generate-launch.sh" "${LAYERS_DIR}"
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'type = "web"'
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'command = ["launcher"]'
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'args = ["python", "-m", "server"]'
}

@test "generate-launch: multiple Procfile processes produce multiple blocks" {
  printf 'web: python -m server\nworker: python -m worker\n' > Procfile
  run "${REPO_ROOT}/rootfs/usr/local/bin/generate-launch.sh" "${LAYERS_DIR}"
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'type = "web"'
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'type = "worker"'
  [ "$(grep -c '\[\[processes\]\]' "${LAYERS_DIR}/launch.toml")" -eq 2 ]
}

@test "generate-launch: app-provided launch.toml is copied verbatim" {
  printf '[[processes]]\n  type = "custom"\n' > launch.toml
  run "${REPO_ROOT}/rootfs/usr/local/bin/generate-launch.sh" "${LAYERS_DIR}"
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'type = "custom"'
}

@test "generate-launch: neither Procfile nor launch.toml exits 1" {
  run "${REPO_ROOT}/rootfs/usr/local/bin/generate-launch.sh" "${LAYERS_DIR}"
  [ "$status" -eq 1 ]
  [[ "${output}" == *"no Procfile and launch.toml"* ]]
}

@test "generate-launch: Procfile takes precedence over launch.toml" {
  printf 'web: python -m server\n' > Procfile
  printf '[[processes]]\n  type = "stale"\n' > launch.toml
  run "${REPO_ROOT}/rootfs/usr/local/bin/generate-launch.sh" "${LAYERS_DIR}"
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'type = "web"'
  ! grep -q 'stale' "${LAYERS_DIR}/launch.toml"
}

# TODO: current sed 's/ /", "/g' splits inside quoted args and does not escape
# quotes, producing invalid TOML — pinned as-is, not fixed here.
@test "generate-launch: quoted args split on spaces (current behavior, known quirk)" {
  printf 'web: cmd "a b"\n' > Procfile
  run "${REPO_ROOT}/rootfs/usr/local/bin/generate-launch.sh" "${LAYERS_DIR}"
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/launch.toml" 'args = ["cmd", ""a", "b""]'
}
