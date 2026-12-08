#!/usr/bin/env bash
# Podman-native e2e smoke tests: build the stack images and the builder once,
# then `pack build` a minimal sample app per language and run it.
#
#   PROFILE=core ./e2e.sh          # python only (PR gate)
#   PROFILE=extended ./e2e.sh      # all seven languages (push/tag/cron)
#
# Environment:
#   CODENAME         tag namespace for locally built images (default: e2e)
#   E2E_BASE_IMAGE   override for the drycc/base run image (default:
#                    ${DEV_REGISTRY:-registry.drycc.cc}/drycc/base:$CODENAME)
#   PROFILE          core | extended (default: core)
#   E2E_ONLY         run a single language regardless of PROFILE
#
# This file doubles as a library: harness-test.sh sources it with stubbed
# podman/pack on PATH and overrides build_stack/build_builder, so main only
# runs when executed directly.
set -Eeuo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${TESTS_DIR}/.." && pwd)"
TEST_TMP_DIR="$(mktemp -d /tmp/pack-images-e2e.XXXXXX)"
trap 'rm -rf "${TEST_TMP_DIR}"' EXIT

# shellcheck disable=SC1091
. "${TESTS_DIR}/lib.sh"

E2E_CODENAME="${CODENAME:?CODENAME must be set (Woodpecker injects it; pass it locally, e.g. CODENAME=trixie)}"
E2E_REGISTRY=${E2E_REGISTRY:-localhost/e2e}
# DEV_REGISTRY is injected by Woodpecker and required unconditionally, even
# when E2E_BASE_IMAGE overrides the full base reference
E2E_DEV_REGISTRY="${DEV_REGISTRY:?DEV_REGISTRY must be set (Woodpecker injects it; pass it locally)}"
# the base image comes from that registry; E2E_BASE_IMAGE may override the
# full reference
E2E_BASE_IMAGE=${E2E_BASE_IMAGE:-${E2E_DEV_REGISTRY}/drycc/base:${E2E_CODENAME}}
E2E_PLATFORM=linux
case "$(uname -m)" in
  x86_64) E2E_ARCH="amd64" ;;
  aarch64) E2E_ARCH="arm64" ;;
  *) e2e_fail "unsupported architecture: $(uname -m)"; exit 1 ;;
esac
RUN_IMAGE="${E2E_REGISTRY}/drycc/pack:${E2E_CODENAME}-${E2E_PLATFORM}-${E2E_ARCH}"
BUILD_IMAGE="${RUN_IMAGE}-build"
BUILDER_IMAGE="${E2E_REGISTRY}/drycc/buildpacks:${E2E_CODENAME}-${E2E_PLATFORM}-${E2E_ARCH}"
STACK_ID="drycc-${E2E_CODENAME}"
PLATFORM_API=${PLATFORM_API:-0.14}
export E2E_CODENAME E2E_REGISTRY BUILDER_IMAGE

CORE_LANGS=(python)
EXTENDED_LANGS=(python node go java ruby rust php)

# every Procfile prints "<lang> e2e ok" on stdout
ensure_podman_socket() {
  if [ -n "${DOCKER_HOST:-}" ]; then
    e2e_log "using DOCKER_HOST: ${DOCKER_HOST}"
    return 0
  fi
  # Always run our own service with no idle timeout. The system podman socket
  # (e.g. podman.socket) closes idle API connections, and pack's image export
  # uploads a large stream over that API — the server then drops it mid-flight
  # ("io: read/write on closed pipe", "server closed idle connection"), which
  # is what broke CI for every image larger than python's.
  local socket
  socket="${E2E_PODMAN_SOCKET:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/pack-e2e/podman.sock}"
  # A leftover socket file from a previous pipeline is not a running service:
  # its process is gone, so verify with a ping before reusing it.
  if [ -S "${socket}" ] && curl -fsS --unix-socket "${socket}" \
      "http://localhost/_ping" >/dev/null 2>&1; then
    e2e_log "reusing e2e podman service socket: ${socket}"
  else
    e2e_log "starting podman system service (no idle timeout) on ${socket}"
    rm -f "${socket}"
    mkdir -p "$(dirname "${socket}")"
    podman system service --time=0 "unix://${socket}" \
      >"${TEST_TMP_DIR}/podman-service.log" 2>&1 &
    local waited=0
    local wait_secs="${E2E_SOCKET_WAIT:-30}"
    while [ "${waited}" -lt "${wait_secs}" ]; do
      if [ -S "${socket}" ] && curl -fsS --unix-socket "${socket}" \
          "http://localhost/_ping" >/dev/null 2>&1; then
        break
      fi
      sleep 1
      waited=$((waited + 1))
    done
  fi
  if ! curl -fsS --unix-socket "${socket}" "http://localhost/_ping" >/dev/null 2>&1; then
    e2e_fail "podman socket ${socket} did not come up (see ${TEST_TMP_DIR}/podman-service.log)"
    exit 1
  fi
  export DOCKER_HOST="unix://${socket}"
  e2e_log "podman socket: ${socket} (DOCKER_HOST set)"
}

ensure_pack() {
  if command -v pack >/dev/null 2>&1; then
    e2e_log "pack cli: $(command -v pack)"
    return 0
  fi
  local version="0.40.11" asset
  case "$(uname -m)" in
    x86_64) asset="pack-v${version}-linux.tgz" ;;
    aarch64) asset="pack-v${version}-linux-arm64.tgz" ;;
    *) e2e_fail "unsupported architecture: $(uname -m)"; return 1 ;;
  esac
  mkdir -p "${TEST_TMP_DIR}/bin"
  e2e_log "downloading pack cli v${version} (${asset})"
  curl -fsSL "https://github.com/buildpacks/pack/releases/download/v${version}/${asset}" \
    -o "${TEST_TMP_DIR}/pack.tgz"
  tar -xzf "${TEST_TMP_DIR}/pack.tgz" -C "${TEST_TMP_DIR}/bin" pack
  chmod +x "${TEST_TMP_DIR}/bin/pack"
  export PATH="${TEST_TMP_DIR}/bin:${PATH}"
}

build_stack() {
  e2e_log "building run/build stack images (CODENAME=${E2E_CODENAME})"
  # equivalent of `make pack` without --pull: the base image is pulled from
  # the upstream registry, the build stage reuses the local run image
  podman build --pull -f "${REPO_ROOT}/Dockerfile.run" \
    --build-arg "STACK_ID=${STACK_ID}" \
    --build-arg "BASE_IMAGE=${E2E_BASE_IMAGE}" \
    -t "${RUN_IMAGE}" "${REPO_ROOT}"
  podman build -f "${REPO_ROOT}/Dockerfile.build" \
    --build-arg "BASE_IMAGE=${RUN_IMAGE}" \
    --build-arg "PLATFORM_API=${PLATFORM_API}" \
    -t "${BUILD_IMAGE}" "${REPO_ROOT}"
}

build_builder() {
  e2e_log "creating builder image ${BUILDER_IMAGE}"
  bash "${REPO_ROOT}/_scripts/sync-versions.sh"
  local suffix="${E2E_PLATFORM}.${E2E_ARCH}" lang
  for lang in go java node php python ruby rust; do
    BUILDPACK_API=0.11 STACK_ID="${STACK_ID}" \
      python3 "${REPO_ROOT}/_scripts/utils.py" toml \
      "buildpacks/${lang}/buildpack.tmpl" "buildpacks/${lang}/buildpack.toml"
  done
  STACK_ID="${STACK_ID}" LIFECYCLE_VERSION=v0.20.18 \
    STACK_RUN_IMAGE="${RUN_IMAGE}" STACK_BUILD_IMAGE="${BUILD_IMAGE}" \
    python3 "${REPO_ROOT}/_scripts/utils.py" toml \
    "${REPO_ROOT}/builder.toml" "${REPO_ROOT}/builder.toml.${suffix}"
  DOCKER_HOST="${DOCKER_HOST:-unix://$(podman info -f "{{.Host.RemoteSocket.Path}}")}" \
    pack builder create "${BUILDER_IMAGE}" \
    --config "${REPO_ROOT}/builder.toml.${suffix}" \
    --pull-policy if-not-present
  rm -rf "${REPO_ROOT}/builder.toml.${suffix}" "${REPO_ROOT}"/buildpacks/*/buildpack.toml
  # untrusted builders get their lifecycle wrapped in a container with
  # /var/run/docker.sock bind-mounted — impossible under rootless podman.
  pack config trusted-builders add "${BUILDER_IMAGE}" >/dev/null 2>&1 || true
}

# test_app <lang>: pack build the sample app and assert its Procfile output
test_app() {
  local lang="$1"
  local logfile="${TEST_TMP_DIR}/${lang}.log"
  local appdir="${TESTS_DIR}/apps/${lang}"
  local start_cmd clear_cache_opt=""
  start_cmd="$(sed -n 's/^web: //p' "${appdir}/Procfile")"
  # pack layer caches make CI runs fast; after a versions.env bump the stale
  # cache can be cleared with E2E_CLEAR_CACHE=1
  if [ "${E2E_CLEAR_CACHE:-0}" = "1" ]; then
    clear_cache_opt="--clear-cache"
  fi
  e2e_log "pack build ${lang} sample app"
  # E2E_BUILD_TIMEOUT=0 (default) disables the cap; large first builds on
  # slow agents (e.g. java on arm64) legitimately exceed ten minutes
  # shellcheck disable=SC2086
  if ! timeout "${E2E_BUILD_TIMEOUT:-0}" pack ${E2E_PACK_FLAGS:-} build "e2e-${lang}" \
      --path "${appdir}" \
      --builder "${BUILDER_IMAGE}" \
      --pull-policy if-not-present \
      --docker-host inherit \
      --network host \
      --env "DRYCC_APP=${lang}" \
      ${clear_cache_opt} 2>&1 | tee "${logfile}"; then
    e2e_fail "pack build ${lang} failed" "${logfile}"
    return 1
  fi
  # The project writes launch.toml at <layers>/launch.toml, which the current
  # lifecycle does not negotiate as a default process (unit-tested elsewhere),
  # so run the Procfile command through the launcher entrypoint explicitly.
  local out
  # shellcheck disable=SC2086
  if ! out="$(podman run --rm "e2e-${lang}" ${start_cmd} 2>&1)"; then
    e2e_fail "podman run e2e-${lang} failed" "${logfile}"
    return 1
  fi
  if [[ "${out}" != *"${lang} e2e ok"* ]]; then
    e2e_fail "e2e-${lang} output does not contain '${lang} e2e ok': ${out}" "${logfile}"
    return 1
  fi
  e2e_log "${lang}: PASS"
}

main() {
  local profile="${PROFILE:-core}"
  local langs
  case "${profile}" in
    core) langs=("${CORE_LANGS[@]}") ;;
    extended) langs=("${EXTENDED_LANGS[@]}") ;;
    *) e2e_fail "unknown PROFILE: ${profile} (core|extended)"; exit 1 ;;
  esac
  if [ -n "${E2E_ONLY:-}" ]; then
    langs=("${E2E_ONLY}")
  fi
  # builder.toml and buildpack templates use repo-root-relative paths
  cd "${REPO_ROOT}"
  ensure_podman_socket
  ensure_pack
  build_stack
  build_builder
  local lang
  for lang in "${langs[@]}"; do
    test_app "${lang}" || exit 1
  done
  e2e_log "all ${profile} scenarios passed"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
