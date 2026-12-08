# Lifecycle Image Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build, test, and publish a multi-architecture Drycc lifecycle OCI image containing official CNB lifecycle binaries on drycc/base.

**Architecture:** A small Python metadata reader extracts lifecycle descriptors from the official release archive. A shell build script verifies pinned hashes, caches the archive under `.tools/`, and invokes podman with generated metadata; `Dockerfile.lifecycle` installs the standard `/cnb` tree. Woodpecker builds native amd64/arm64 images and publishes a manifest.

**Tech Stack:** Bash, Python 3.11+ stdlib (`tarfile`, `tomllib`, `json`), Podman, bats/unittest, Woodpecker matrix pipelines, plugins/manifest.

**Spec:** `docs/specs/2026-12-08-lifecycle-image-design.md`

## Global Constraints

- Use official lifecycle release binaries and repository-pinned SHA256 values; never commit binaries.
- Use the standard `/cnb` layout and `${DEV_REGISTRY}/drycc/base:${CODENAME}`; do not add `/opt/drycc` compatibility links.
- Require injected `DEV_REGISTRY` and `CODENAME` without literal/default fallbacks; manifest templates use `{{registry}}` and receive `DRYCC_REGISTRY` from CI.
- Preserve `io.buildpacks.lifecycle.version`, `io.buildpacks.lifecycle.apis`, and `io.buildpacks.builder.metadata` from release metadata.
- Support linux/amd64 (`x86-64` release asset) and linux/arm64 (`arm64` release asset); reject a Podman host/target mismatch before downloading.
- Use `podman build --pull=always` so managed-base fixes are not hidden by a stale local tag.
- Make the lifecycle pipeline's `test-linux` dependency optional so cron remains eligible when test-linux does not accept cron.
- Do not change builder.toml, imagebuilder, buildpack runtime versions, or existing pack image behavior.
- Keep the existing trusted e2e path and add untrusted lifecycle-image coverage.

## Review Focus

- Wrong architecture or release tag: the build must fail rather than silently produce a mismatched image; covered by shell unit tests.
- Corrupt/stale cached archive: checksum verification must run for downloads and cache hits; covered by shell unit tests.
- API metadata drift: labels must be derived from `lifecycle.toml`; covered by Python unit tests and image inspection.
- Pack lifecycle-image extraction: the lifecycle tree must be present in the final filesystem layer; covered by real untrusted pack e2e.
- Manifest architecture selection: both native images must map to the correct platform; covered by template assertions and CI publication.

---

### Task 1: Lifecycle Archive and Image Builder

**Files:**
- Create: `_scripts/lifecycle.py`
- Create: `_scripts/lifecycle.sha256`
- Create: `_scripts/build-lifecycle.sh`
- Create: `Dockerfile.lifecycle`
- Create: `tests/unit/test_lifecycle.py`
- Create: `tests/unit/lifecycle.bats`
- Create: `tests/stub/podman` (symlink to `_stub`)

**Interfaces:**
- `lifecycle.py metadata <archive>` prints three single-line values in order: lifecycle version, compact APIs JSON, compact legacy builder-metadata JSON.
- `build-lifecycle.sh` consumes `LIFECYCLE_VERSION`, `ARCH`, `BASE_IMAGE`, and `LIFECYCLE_IMAGE`; optional `LIFECYCLE_CHECKSUMS` overrides the checksum file for tests.
- The script produces `.tools/lifecycle/lifecycle-v<version>+linux.<asset-arch>.tgz` and builds `LIFECYCLE_IMAGE` using `Dockerfile.lifecycle`.

- [ ] **Step 1: Verify the clean baseline**

Run: `DEV_REGISTRY=registry.drycc.cc make test`
Expected: existing style and unit suites pass.

- [ ] **Step 2: Add failing metadata tests**

Create a synthetic release archive in `tests/unit/test_lifecycle.py` with literal API/version TOML. Assert the three metadata lines, compact JSON semantics, legacy metadata using the first supported API entries, and missing-descriptor failure.

- [ ] **Step 3: Run metadata tests RED**

Run the new unittest inside the test container or through `make test-unit`.
Expected: failure because `_scripts/lifecycle.py` does not exist.

- [ ] **Step 4: Implement the metadata reader**

Implement tar.gz descriptor lookup, TOML parsing, compact JSON encoding, and the three-line CLI output. Keep architecture mapping in the shell builder.

- [ ] **Step 5: Add failing shell-builder tests**

Cover amd64/arm64 asset names and URLs, checksum rejection before podman, cache reuse without a second curl, and podman build arguments containing the archive and all generated labels. Use the curl stub plus a new generic podman stub and a test-owned checksum file.

- [ ] **Step 6: Run shell tests RED, then implement the builder**

Run `make test-unit` and confirm lifecycle.bats fails before implementation. Add `_scripts/build-lifecycle.sh`, `_scripts/lifecycle.sha256`, and `Dockerfile.lifecycle`; verify downloads before moving them into the cache, verify cached files too, and invoke podman with the metadata build arguments.

- [ ] **Step 7: Run Task 1 verification**

Run: `DEV_REGISTRY=registry.drycc.cc make test`
Expected: all style and unit tests pass.

- [ ] **Step 8: Commit Task 1**

Commit the archive/image builder and tests with `feat(lifecycle): add image build script`.

### Task 2: Make Targets and Multi-architecture Publication

**Files:**
- Modify: `Makefile`
- Modify: `Dockerfile.test` (add `make` for Make-target contract tests)
- Create: `.woodpecker/build-linux-lifecycle.yml`
- Create: `.woodpecker/manifest-lifecycle.yml`
- Create: `.woodpecker/manifest-lifecycle.tmpl`
- Create: `tests/unit/lifecycle-ci.bats`
- Modify: `README.md`

**Interfaces:**
- `LIFECYCLE_IMAGE` is `${DRYCC_REGISTRY}/drycc/lifecycle:${CODENAME}-${PLATFORM}-${ARCH}`.
- `make lifecycle` invokes `_scripts/build-lifecycle.sh`; `make publish-lifecycle` builds and pushes that native image.
- The manifest target is `registry.drycc.cc/drycc/lifecycle:${CODENAME}` with native `linux/amd64` and `linux/arm64` entries.

- [ ] **Step 1: Add failing Make/CI contract tests**

Assert Make target wiring, both matrix platforms, both manifest entries, registry/codename substitution, and pipeline dependencies. Update the README as human-facing documentation without adding a source-text-only test for it.

- [ ] **Step 2: Run contract tests RED**

Run the new bats file and confirm the lifecycle targets/pipeline files are absent.

- [ ] **Step 3: Implement Make targets and Woodpecker pipelines**

Mirror `build-linux-pack.yml`, `manifest-pack.yml`, and the existing manifest templates without changing their existing pack/buildpacks pipelines.

- [ ] **Step 4: Verify and commit Task 2**

Run `DEV_REGISTRY=registry.drycc.cc make test` and the new contract tests. Commit with `ci(lifecycle): publish multi-arch image`.

### Task 3: Real Untrusted Pack Validation

**Files:**
- Modify: `_tests/e2e.sh`
- Modify: `_tests/README.md`

**Interfaces:**
- `build_lifecycle` builds the local native `LIFECYCLE_IMAGE` before builder creation.
- `test_app <lang> [trusted|untrusted]` defaults to the existing trusted behavior; untrusted mode omits `--trust-builder`, passes `--lifecycle-image ${LIFECYCLE_IMAGE}`, uses `--pull-policy never` because all e2e inputs are local and pack otherwise resolves a platform digest through the registry, uses a distinct app image/log name, and validates the same process output. After the normal language loop, the first selected language runs once in untrusted mode (python in core/extended, or the sole `E2E_ONLY` language).

- [ ] **Step 1: Add failing e2e harness assertions**

Update the harness test to require lifecycle image construction and one additional untrusted python build while preserving existing language selection behavior.

- [ ] **Step 2: Run harness tests RED**

Run `make test-e2e-harness`; expected failure because the lifecycle build and untrusted mode are not implemented.

- [ ] **Step 3: Implement lifecycle build and untrusted test mode**

Keep all existing pack flags unchanged apart from the trust/lifecycle argument selection and distinct untrusted output name.

- [ ] **Step 4: Run harness and real python verification**

Run `make test-e2e-harness`, then `CODENAME=trixie DEV_REGISTRY=registry.drycc.cc E2E_ONLY=python make test-e2e`. Expected: both trusted and untrusted python apps build and print `python e2e ok`; lifecycle image metadata and architecture match the host.

- [ ] **Step 5: Run final checks and commit**

Run `DEV_REGISTRY=registry.drycc.cc make test`, `make test-e2e-harness`, and `git diff --check`. Update `_tests/README.md` and commit with `test(lifecycle): exercise untrusted pack build`.
