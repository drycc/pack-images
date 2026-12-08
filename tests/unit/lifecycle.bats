#!/usr/bin/env bats

load '../lib/test_helper'

setup() {
  setup_test
  export LIFECYCLE_VERSION="v0.20.18-test"
  export ARCH="amd64"
  export DEV_REGISTRY="registry.example.com"
  export CODENAME="test"
  export LIFECYCLE_IMAGE="registry.example.com/drycc/lifecycle:test-linux-amd64"
  export STUB_CURL_FIXTURE="${TEST_TMP_DIR}/lifecycle-fixture.tgz"
  export LIFECYCLE_CHECKSUMS="${TEST_TMP_DIR}/lifecycle.sha256"
  export STUB_PODMAN_BEHAVIOR='if [ "${1:-}" = "info" ]; then printf "%s\n" "${STUB_PODMAN_ARCH:-amd64}"; fi'

  python3 - "${STUB_CURL_FIXTURE}" <<'PY'
import io
import sys
import tarfile

contents = b'''[apis.buildpack]
deprecated = []
supported = ["0.8", "0.11"]
[apis.platform]
deprecated = []
supported = ["0.9", "0.14"]
[lifecycle]
version = "0.20.18-test"
'''
with tarfile.open(sys.argv[1], "w:gz") as archive:
    info = tarfile.TarInfo("lifecycle.toml")
    info.size = len(contents)
    archive.addfile(info, io.BytesIO(contents))
PY
  printf '%s  %s\n' "$(sha256sum "${STUB_CURL_FIXTURE}" | cut -d' ' -f1)" \
    "lifecycle-v0.20.18-test+linux.x86-64.tgz" >"${LIFECYCLE_CHECKSUMS}"
}

teardown() {
  rm -f "${REPO_ROOT}"/.tools/lifecycle/lifecycle-v0.20.18-test+*
  teardown_test
}

@test "lifecycle image: amd64 downloads x86-64 and builds with release metadata" {
  run bash "${REPO_ROOT}/_scripts/build-lifecycle.sh"
  [ "$status" -eq 0 ]

  assert_file_contains "${STUB_LOG}" "curl -fsSL https://github.com/buildpacks/lifecycle/releases/download/v0.20.18-test/lifecycle-v0.20.18-test+linux.x86-64.tgz"
  assert_file_contains "${STUB_LOG}" "podman build"
  assert_file_contains "${STUB_LOG}" "--pull=always"
  assert_file_contains "${STUB_LOG}" "LIFECYCLE_ARCHIVE=.tools/lifecycle/lifecycle-v0.20.18-test+linux.x86-64.tgz"
  assert_file_contains "${STUB_LOG}" "LIFECYCLE_VERSION=0.20.18-test"
  assert_file_contains "${STUB_LOG}" "DEV_REGISTRY=registry.example.com"
  assert_file_contains "${STUB_LOG}" "CODENAME=test"
  assert_file_contains "${STUB_LOG}" 'LIFECYCLE_APIS={"buildpack":{"deprecated":[],"supported":["0.8","0.11"]},"platform":{"deprecated":[],"supported":["0.9","0.14"]}}'
  assert_file_contains "${STUB_LOG}" 'LIFECYCLE_BUILDER_METADATA={"lifecycle":{"version":"0.20.18-test"},"api":{"buildpack":"0.8","platform":"0.9"}}'
}

@test "lifecycle image: arm64 uses the arm64 release asset" {
  export ARCH="arm64"
  export STUB_PODMAN_ARCH="arm64"
  export LIFECYCLE_IMAGE="registry.example.com/drycc/lifecycle:test-linux-arm64"
  printf '%s  %s\n' "$(sha256sum "${STUB_CURL_FIXTURE}" | cut -d' ' -f1)" \
    "lifecycle-v0.20.18-test+linux.arm64.tgz" >"${LIFECYCLE_CHECKSUMS}"

  run bash "${REPO_ROOT}/_scripts/build-lifecycle.sh"
  [ "$status" -eq 0 ]
  assert_file_contains "${STUB_LOG}" "lifecycle-v0.20.18-test+linux.arm64.tgz"
  assert_file_contains "${STUB_LOG}" "--tag ${LIFECYCLE_IMAGE}"
}

@test "lifecycle image: cached archive is reverified without downloading again" {
  mkdir -p "${REPO_ROOT}/.tools/lifecycle"
  cp "${STUB_CURL_FIXTURE}" "${REPO_ROOT}/.tools/lifecycle/lifecycle-v0.20.18-test+linux.x86-64.tgz"

  run bash "${REPO_ROOT}/_scripts/build-lifecycle.sh"
  [ "$status" -eq 0 ]
  run bash "${REPO_ROOT}/_scripts/build-lifecycle.sh"
  [ "$status" -eq 0 ]

  [ "$(grep -c '^curl ' "${STUB_LOG}" || true)" -eq 0 ]
  [ "$(grep -c '^podman build ' "${STUB_LOG}")" -eq 2 ]
}

@test "lifecycle image: checksum mismatch fails before podman" {
  printf '%s  %s\n' "0000000000000000000000000000000000000000000000000000000000000000" \
    "lifecycle-v0.20.18-test+linux.x86-64.tgz" >"${LIFECYCLE_CHECKSUMS}"

  run bash "${REPO_ROOT}/_scripts/build-lifecycle.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"checksum mismatch"* ]]
  [ "$(grep -c '^podman build ' "${STUB_LOG}" || true)" -eq 0 ]
}

@test "lifecycle image: DEV_REGISTRY is required" {
  unset DEV_REGISTRY
  export BASE_IMAGE="registry.example.com/drycc/base:test"
  run bash "${REPO_ROOT}/_scripts/build-lifecycle.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"DEV_REGISTRY must be set"* ]]
  [ "$(grep -c '^podman ' "${STUB_LOG}" || true)" -eq 0 ]
}

@test "lifecycle image: requested architecture must match the podman host" {
  export ARCH="arm64"
  export STUB_PODMAN_ARCH="amd64"
  run bash "${REPO_ROOT}/_scripts/build-lifecycle.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"native architecture mismatch: requested arm64, podman host amd64"* ]]
  [ "$(grep -c '^curl ' "${STUB_LOG}" || true)" -eq 0 ]
  [ "$(grep -c '^podman build ' "${STUB_LOG}" || true)" -eq 0 ]
}

@test "lifecycle image: unsupported architecture fails before download" {
  export ARCH="ppc64le"
  run bash "${REPO_ROOT}/_scripts/build-lifecycle.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"unsupported architecture: ppc64le"* ]]
  [ "$(grep -c '^curl ' "${STUB_LOG}" || true)" -eq 0 ]
}
