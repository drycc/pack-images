#!/usr/bin/env bash
# Verify every default version in versions.env is published on
# download.drycc.cc for the codename in use.
#
#   CODENAME=trixie DEV_REGISTRY=registry.drycc.cc _scripts/check-versions.sh
#
# The OS flavour (e.g. debian-13) is read from the base image's own
# /etc/os-release — the same source install-stack uses at build time — so no
# codename→debian-N mapping is assumed here. Network-bound: run manually or
# from a scheduled CI job, not on every PR.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
. "${REPO_ROOT}/versions.env"

CODENAME="${CODENAME:-}"
if [ -z "${CODENAME}" ]; then
  echo "CODENAME is required (Woodpecker injects it; pass it locally, e.g. CODENAME=trixie)" >&2
  exit 2
fi
BASE_REGISTRY="${DEV_REGISTRY:?DEV_REGISTRY must be set (Woodpecker injects it; pass it locally)}"
BASE_IMAGE="${E2E_BASE_IMAGE:-${BASE_REGISTRY}/drycc/base:${CODENAME}}"
ARCH="${ARCH:-${STACK_ARCH:-amd64}}"
BASE_URL="${STACK_DOWNLOAD_URL:-https://download.drycc.cc/stacks}"

# ask the base image itself which distro/version it is
if [ -z "${OS_FLAVOUR:-}" ]; then
  OS_FLAVOUR="$(podman run --rm --entrypoint sh "${BASE_IMAGE}" \
    -c '. /etc/os-release; printf "%s-%s" "${ID}" "${VERSION_ID}"' 2>/dev/null | tail -1 || true)"
fi
if [ -z "${OS_FLAVOUR}" ]; then
  echo "cannot determine OS flavour from ${BASE_IMAGE} (set OS_FLAVOUR to override)" >&2
  exit 2
fi

missing=0
check() {
  local name="$1" version="$2"
  local filename="${name}-${version}-linux-${ARCH}-${OS_FLAVOUR}.tar.gz"
  local url="${BASE_URL}/${name}/${filename}"
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' "${url}")"
  if [ "${code}" = "200" ]; then
    printf 'OK      %s %s\n' "${name}" "${version}"
  else
    printf 'MISSING %s %s (%s, HTTP %s)\n' "${name}" "${version}" "${filename}" "${code}" >&2
    missing=$((missing + 1))
  fi
}

check python "${PYTHON_DEFAULT_VERSION}"
check go "${GO_DEFAULT_VERSION}"
check node "${NODE_DEFAULT_VERSION}"
check java "${JAVA_DEFAULT_VERSION}"
check ruby "${RUBY_DEFAULT_VERSION}"
check rust "${RUST_DEFAULT_VERSION}"
check php "${PHP_DEFAULT_VERSION}"
check nginx "${NGINX_DEFAULT_VERSION}"

if [ "${missing}" -ne 0 ]; then
  echo "${missing} default version(s) missing for ${CODENAME} (${OS_FLAVOUR})" >&2
  exit 1
fi
echo "all default versions available for ${CODENAME} (${OS_FLAVOUR})"