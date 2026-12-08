#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIFECYCLE_VERSION="${LIFECYCLE_VERSION:?LIFECYCLE_VERSION is required}"
ARCH="${ARCH:?ARCH is required}"
DEV_REGISTRY="${DEV_REGISTRY:?DEV_REGISTRY must be set by Woodpecker; no default is allowed}"
CODENAME="${CODENAME:?CODENAME must be set by Woodpecker; no default is allowed}"
LIFECYCLE_IMAGE="${LIFECYCLE_IMAGE:?LIFECYCLE_IMAGE is required}"
LIFECYCLE_CHECKSUMS="${LIFECYCLE_CHECKSUMS:-${REPO_ROOT}/_scripts/lifecycle.sha256}"

case "${ARCH}" in
  amd64) asset_arch="x86-64" ;;
  arm64) asset_arch="arm64" ;;
  *) echo "unsupported architecture: ${ARCH}" >&2; exit 2 ;;
esac

podman_arch="$(podman info --format '{{.Host.Arch}}')"
if [[ "${podman_arch}" != "${ARCH}" ]]; then
  echo "native architecture mismatch: requested ${ARCH}, podman host ${podman_arch}" >&2
  exit 2
fi

release_version="${LIFECYCLE_VERSION#v}"
asset="lifecycle-v${release_version}+linux.${asset_arch}.tgz"
url="https://github.com/buildpacks/lifecycle/releases/download/v${release_version}/${asset}"
cache_dir="${REPO_ROOT}/.tools/lifecycle"
archive="${cache_dir}/${asset}"
mkdir -p "${cache_dir}"

expected="$(awk -v asset="${asset}" '$2 == asset {print $1}' "${LIFECYCLE_CHECKSUMS}")"
if [[ -z "${expected}" ]]; then
  echo "no pinned checksum for ${asset}" >&2
  exit 2
fi

archive_to_check="${archive}"
downloaded=0
if [[ ! -f "${archive}" ]]; then
  archive_to_check="${archive}.tmp"
  curl -fsSL "${url}" -o "${archive_to_check}"
  downloaded=1
fi

actual="$(sha256sum "${archive_to_check}" | awk '{print $1}')"
if [[ "${actual}" != "${expected}" ]]; then
  echo "checksum mismatch for ${asset}: expected ${expected}, got ${actual}" >&2
  if [[ "${downloaded}" -eq 1 ]]; then
    rm -f "${archive_to_check}"
  fi
  exit 1
fi
if [[ "${downloaded}" -eq 1 ]]; then
  mv "${archive_to_check}" "${archive}"
fi

metadata_file="${cache_dir}/${asset}.metadata"
python3 "${REPO_ROOT}/_scripts/lifecycle.py" metadata "${archive}" >"${metadata_file}"
mapfile -t metadata <"${metadata_file}"
if [[ "${#metadata[@]}" -ne 3 ]]; then
  echo "invalid lifecycle metadata for ${asset}" >&2
  exit 1
fi

podman build -f "${REPO_ROOT}/Dockerfile.lifecycle" \
  --pull=always \
  --build-arg "DEV_REGISTRY=${DEV_REGISTRY}" \
  --build-arg "CODENAME=${CODENAME}" \
  --build-arg "LIFECYCLE_ARCHIVE=.tools/lifecycle/${asset}" \
  --build-arg "LIFECYCLE_VERSION=${metadata[0]}" \
  --build-arg "LIFECYCLE_APIS=${metadata[1]}" \
  --build-arg "LIFECYCLE_BUILDER_METADATA=${metadata[2]}" \
  --tag "${LIFECYCLE_IMAGE}" \
  "${REPO_ROOT}"
