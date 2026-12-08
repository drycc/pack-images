#!/usr/bin/env bash
# Materialize per-buildpack default-version files from versions.env.
#
# detect scripts read buildpacks/<lang>/default-version (and
# buildpacks/php/default-nginx-version) at runtime; those files are
# generated, git-ignored artifacts. Run this after editing versions.env
# and before `make buildpack` / `make test-unit` (both do it automatically).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
. "${REPO_ROOT}/versions.env"

write_version() {
  local lang="$1" version="$2"
  printf '%s\n' "${version}" >"${REPO_ROOT}/buildpacks/${lang}/default-version"
}

write_version python "${PYTHON_DEFAULT_VERSION}"
write_version go "${GO_DEFAULT_VERSION}"
write_version node "${NODE_DEFAULT_VERSION}"
write_version java "${JAVA_DEFAULT_VERSION}"
write_version ruby "${RUBY_DEFAULT_VERSION}"
write_version rust "${RUST_DEFAULT_VERSION}"
write_version php "${PHP_DEFAULT_VERSION}"
printf '%s\n' "${NGINX_DEFAULT_VERSION}" >"${REPO_ROOT}/buildpacks/php/default-nginx-version"