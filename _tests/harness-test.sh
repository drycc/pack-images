#!/usr/bin/env bash
# Offline self-test for the e2e harness: sources e2e.sh with fake podman/pack
# on PATH and overridden build_stack/build_builder, then checks the
# orchestration logic without network or containers.
set -Eeuo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

FAILURES=0

assert_contains() {
  local haystack="$1" needle="$2" message="$3"
  if [[ "${haystack}" != *"${needle}"* ]]; then
    printf 'FAIL: %s\n  expected to contain: %s\n' "${message}" "${needle}" >&2
    FAILURES=$((FAILURES + 1))
  fi
}

assert_eq() {
  local got="$1" want="$2" message="$3"
  if [ "${got}" != "${want}" ]; then
    printf 'FAIL: %s\n  got: %s\n  want: %s\n' "${message}" "${got}" "${want}" >&2
    FAILURES=$((FAILURES + 1))
  fi
}

assert_not_contains() {
  local haystack="$1" needle="$2" message="$3"
  if [[ "${haystack}" == *"${needle}"* ]]; then
    printf 'FAIL: %s\n  expected not to contain: %s\n' "${message}" "${needle}" >&2
    FAILURES=$((FAILURES + 1))
  fi
}

FAKE_BIN="$(mktemp -d)"
FAKE_PACK_BIN="$(mktemp -d)"
CALL_LOG="$(mktemp)"

cat > "${FAKE_BIN}/podman" <<'EOF'
#!/usr/bin/env bash
echo "podman $*" >> "${CALL_LOG}"
if [ "${PODMAN_INFO_FAIL:-0}" = "1" ] && [ "${1:-}" = "info" ]; then
  exit 1
fi
if [ "${1:-}" = "info" ]; then
  echo "${PODMAN_SOCKET_PATH:-/tmp/fake-podman.sock}"
  exit 0
fi
if [ "${1:-}" = "run" ]; then
  for arg in "$@"; do
    case "${arg}" in
      */e2e-*) base="${arg##*/}"; base="${base#e2e-}"; echo "${base%-untrusted} e2e ok"; exit 0 ;;
      e2e-*) base="${arg#e2e-}"; echo "${base%-untrusted} e2e ok"; exit 0 ;;
    esac
  done
fi
exit 0
EOF

cat > "${FAKE_PACK_BIN}/pack" <<'EOF'
#!/usr/bin/env bash
echo "pack $*" >> "${CALL_LOG}"
if [ "${STUB_FAIL_PACK:-0}" = "1" ] && [ "${1:-}" = "build" ]; then
  echo "simulated pack build failure" >&2
  exit 1
fi
exit 0
EOF

# fake curl for the ensure_pack download path: emits a tgz containing a fake
# pack binary (ensure_pack untars it like the real release asset)
mkdir -p "${FAKE_BIN}/fixture"
printf '#!/usr/bin/env bash\nexit 0\n' > "${FAKE_BIN}/fixture/pack"
tar -czf "${FAKE_BIN}/pack-fixture.tgz" -C "${FAKE_BIN}/fixture" pack

cat > "${FAKE_BIN}/curl" <<'EOF'
#!/usr/bin/env bash
# podman socket ping: fail by default so ensure_podman_socket exercises the
# start-up path; set STUB_CURL_PING_OK=1 to simulate a live service
for arg in "$@"; do
  case "${arg}" in
    */_ping) exit "${STUB_CURL_PING_OK:-1}" ;;
  esac
done
out=""
prev=""
for arg in "$@"; do
  if [ "${prev}" = "-o" ]; then out="${arg}"; fi
  prev="${arg}"
done
if [ -n "${out}" ]; then
  cp "$(dirname "$0")/pack-fixture.tgz" "${out}" 2>/dev/null || cp "/nonexistent" "${out}"
fi
exit 0
EOF

chmod +x "${FAKE_BIN}/podman" "${FAKE_PACK_BIN}/pack" "${FAKE_BIN}/curl"
export CALL_LOG
# isolate every scenario from the host: fake podman/curl come first; the fake
# pack lives in its own dir so the download-fallback scenario can hide it
export PATH="${FAKE_BIN}:${PATH}"

# e2e.sh requires CODENAME/DEV_REGISTRY (Woodpecker-injected in CI); the
# harness supplies test values and never touches a real registry
export CODENAME=test-dev
export DEV_REGISTRY=registry.example.test

# --- load the harness as a library (main must not run on source) ---
# shellcheck disable=SC1091
. "${TESTS_DIR}/e2e.sh"

# override real builds: orchestration only, no containers needed
build_stack() { echo "build_stack $*" >>"${CALL_LOG}"; }
build_lifecycle() { echo "build_lifecycle $*" >>"${CALL_LOG}"; }
build_builder() { echo "build_builder $*" >>"${CALL_LOG}"; }

scenario_core_runs_one_language() {
  : >"${CALL_LOG}"
  PATH="${FAKE_PACK_BIN}:${PATH}" DOCKER_HOST="unix:///tmp/fake-podman.sock" E2E_ONLY='' PROFILE=core main
  assert_eq "$(grep -c '^pack build ' "${CALL_LOG}")" "2" "core runs trusted and untrusted python builds"
  assert_contains "$(grep -c '^build_stack' "${CALL_LOG}")" "1" "build_stack ran once"
  assert_contains "$(grep -c '^build_lifecycle' "${CALL_LOG}")" "1" "build_lifecycle ran once"
  assert_contains "$(grep -c '^build_builder' "${CALL_LOG}")" "1" "build_builder ran once"
  local untrusted
  untrusted="$(grep '^pack build e2e-python-untrusted ' "${CALL_LOG}")"
  assert_contains "${untrusted}" "--lifecycle-image ${LIFECYCLE_IMAGE}" \
    "untrusted build uses the local lifecycle image"
  assert_not_contains "${untrusted}" "--trust-builder" \
    "untrusted build omits trust"
  assert_contains "${untrusted}" "--pull-policy never" \
    "local untrusted build skips registry digest resolution"
  assert_contains "$(grep '^pack build e2e-python ' "${CALL_LOG}")" "--pull-policy if-not-present" \
    "trusted build retains its existing pull policy"
  assert_contains "$(grep '^pack build e2e-python ' "${CALL_LOG}")" "--trust-builder" \
    "existing build retains trusted creator coverage"
}

scenario_extended_runs_all_languages() {
  : >"${CALL_LOG}"
  PATH="${FAKE_PACK_BIN}:${PATH}" DOCKER_HOST="unix:///tmp/fake-podman.sock" E2E_ONLY='' PROFILE=extended main
  assert_eq "$(grep -c '^pack build ' "${CALL_LOG}")" "8" "extended runs seven trusted builds plus one untrusted build"
}

scenario_e2e_only_runs_one_language() {
  : >"${CALL_LOG}"
  PATH="${FAKE_PACK_BIN}:${PATH}" DOCKER_HOST="unix:///tmp/fake-podman.sock" \
    PROFILE=extended E2E_ONLY=go main
  assert_eq "$(grep -c '^pack build ' "${CALL_LOG}")" "2" "E2E_ONLY runs trusted and untrusted forms of one language"
  assert_contains "$(cat "${CALL_LOG}")" "pack build e2e-go" "E2E_ONLY picks the named language"
  assert_contains "$(cat "${CALL_LOG}")" "pack build e2e-go-untrusted" "E2E_ONLY adds only the selected language's untrusted build"
}

scenario_pack_download_fallback() {
  local out rc saved_path="${PATH}"
  PATH="${FAKE_BIN}:/usr/bin:/bin"
  out="$(ensure_pack 2>&1)" && rc=0 || rc=$?
  PATH="${saved_path}"
  assert_eq "${rc}" "0" "ensure_pack downloads when pack is missing"
  assert_contains "${out}" "downloading pack cli" "ensure_pack reports the download"
  [ -x "${TEST_TMP_DIR}/bin/pack" ] || {
    printf 'FAIL: ensure_pack did not install a pack binary\n' >&2
    FAILURES=$((FAILURES + 1))
  }
}

scenario_socket_detection_fails() {
  local out rc
  out="$(unset DOCKER_HOST; E2E_PODMAN_SOCKET=/nonexistent-dir/sock PODMAN_INFO_FAIL=1 ensure_podman_socket 2>&1)" && rc=0 || rc=$?
  assert_eq "${rc}" "1" "missing socket exits 1"
  assert_contains "${out}" "did not come up" "missing socket reports the cause"
}

scenario_socket_service_start_fails() {
  # socket path never comes up even after the service start attempt
  local out rc socket_path="${TEST_TMP_DIR}/definitely-not-a-socket.sock"
  rm -f "${socket_path}"
  out="$(unset DOCKER_HOST; E2E_SOCKET_WAIT=1 E2E_PODMAN_SOCKET="${socket_path}" ensure_podman_socket 2>&1)" && rc=0 || rc=$?
  assert_eq "${rc}" "1" "socket that never comes up exits 1"
  assert_contains "${out}" "did not come up" "stale socket reports the service attempt"
}

scenario_app_failure_reports_diagnostics() {
  : >"${CALL_LOG}"
  local out rc
  out="$(PATH="${FAKE_PACK_BIN}:${PATH}" DOCKER_HOST="unix:///tmp/fake-podman.sock" STUB_FAIL_PACK=1 PROFILE=core main 2>&1)" && rc=0 || rc=$?
  assert_eq "${rc}" "1" "failing app build exits 1"
  assert_contains "${out}" "pack build python failed" "failing app names the language"
  assert_contains "${out}" "tail of" "failing app dumps the log tail"
}

scenario_core_runs_one_language
scenario_extended_runs_all_languages
scenario_e2e_only_runs_one_language
scenario_pack_download_fallback
scenario_socket_detection_fails
scenario_socket_service_start_fails
scenario_app_failure_reports_diagnostics

if [ "${FAILURES}" -ne 0 ]; then
  printf '%s harness-test: %d failure(s)\n' "${E2E_RED}" "${FAILURES}" >&2
  exit 1
fi
printf '%s harness-test: all scenarios passed%s\n' "${E2E_BLUE}" "${E2E_RESET}"
