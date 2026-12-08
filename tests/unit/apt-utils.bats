#!/usr/bin/env bats
# Tests for rootfs/usr/local/bin/apt-utils.sh — sources list handling, dpkg
# extraction and .pc path rewriting. Script is mode 644 (sourced), run via bash.

load '../lib/test_helper'

setup() {
  setup_test
}

teardown() {
  teardown_test
}

@test "apt-utils: .sources-list present is passed to apt-get" {
  touch .sources-list
  run bash -c "source '${REPO_ROOT}/rootfs/usr/local/bin/apt-utils.sh'; apt-update"
  [ "$status" -eq 0 ]
  assert_file_contains "${STUB_LOG}" "sourcelist=${APP_DIR}/.sources-list"
}

@test "apt-utils: without .sources-list the system list is used" {
  run bash -c "source '${REPO_ROOT}/rootfs/usr/local/bin/apt-utils.sh'; apt-update"
  [ "$status" -eq 0 ]
  assert_file_contains "${STUB_LOG}" "sourcelist=/etc/apt/sources.list"
}

@test "apt-utils: dpkg-install downloads, extracts and rewrites .pc paths" {
  export APT_INSTALL_DIR="${LAYERS_DIR}/target"
  export STUB_CURL_BODY="deb-bytes"
  export STUB_DPKG_PREINST="echo ran > '${TEST_TMP_DIR}/preinst-ran'"
  export STUB_DPKG_TREE="usr/lib/x86_64-linux-gnu/pkgconfig/foo.pc"
  export STUB_DPKG_FILE_BODY="libdir=/usr/lib/x86_64-linux-gnu"
  run bash -c "source '${REPO_ROOT}/rootfs/usr/local/bin/apt-utils.sh'; dpkg-install 'http://mirror/foo_1.0.deb'"
  [ "$status" -eq 0 ]
  [ -f "${TEST_TMP_DIR}/preinst-ran" ]
  local pc="${APT_INSTALL_DIR}/usr/lib/x86_64-linux-gnu/pkgconfig/foo.pc"
  [ -f "${pc}" ]
  assert_file_contains "${pc}" "libdir=${APT_INSTALL_DIR}/usr/lib/x86_64-linux-gnu"
}

@test "apt-utils: apt-install fetches one deb per printed uri" {
  # apt-get --print-uris emits one quoted uri per line
  export APT_INSTALL_DIR="${LAYERS_DIR}/target"
  export STUB_APT_GET_BEHAVIOR="printf \"'dep1'\\n'dep2'\\n\""
  run bash -c "source '${REPO_ROOT}/rootfs/usr/local/bin/apt-utils.sh'; apt-install dep1 dep2"
  [ "$status" -eq 0 ]
  grep -q "curl -fsSL -o .*dep1" "${STUB_LOG}"
  grep -q "curl -fsSL -o .*dep2" "${STUB_LOG}"
}

@test "apt-utils: dpkg-install requires APT_INSTALL_DIR" {
  run -127 bash -c "unset APT_INSTALL_DIR; source '${REPO_ROOT}/rootfs/usr/local/bin/apt-utils.sh'; dpkg-install 'http://mirror/foo_1.0.deb'"
  [ "$status" -ne 0 ]
}
