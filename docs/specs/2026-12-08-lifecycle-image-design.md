# Lifecycle Image Build Design

## Intent

Build and publish a Drycc-managed OCI lifecycle image for `pack build --lifecycle-image`, using the official CNB lifecycle release binaries on Drycc's uniformly maintained base image.

## Goals

- Use `${DEV_REGISTRY}/drycc/base:${CODENAME}` and the standard `/cnb` layout; `DEV_REGISTRY` and `CODENAME` are required build inputs with no defaults.
- Pin the official lifecycle release and verify architecture-specific SHA256 checksums before building.
- Keep binaries out of Git; cached/downloaded artifacts live under the existing ignored `.tools/` directory.
- Preserve lifecycle version/API metadata as OCI labels generated from the release's `lifecycle.toml`.
- Build native linux/amd64 and linux/arm64 images and publish a multi-architecture `drycc/lifecycle:${CODENAME}` manifest; fail when the requested architecture differs from the Podman host.
- Pull the managed base image explicitly on every build so publication does not reuse a stale security-patched tag.
- Keep test gating for push/tag/PR while allowing cron publication when the test pipeline is absent.
- Exercise the image through a real untrusted `pack build` in the existing python e2e path while retaining trusted-creator coverage.

## Non-goals

- Do not implement or fork lifecycle behavior.
- Do not change buildpack runtime defaults or existing pack/run/build image contents.
- Do not change `builder.toml` or imagebuilder in this change; switching imagebuilder to the published image is a follow-up.
- Do not add an `/opt/drycc` compatibility layout.

## Image Contract

Per-architecture images are named `drycc/lifecycle:${CODENAME}-linux-amd64` and `drycc/lifecycle:${CODENAME}-linux-arm64`; the manifest is `drycc/lifecycle:${CODENAME}`. The image contains `/cnb/lifecycle.toml` and `/cnb/lifecycle/*`, uses `/layers` as its working directory, and exposes `io.buildpacks.lifecycle.version`, `io.buildpacks.lifecycle.apis`, and legacy `io.buildpacks.builder.metadata` labels.

The official release archive is downloaded at build time, verified against repository-pinned SHA256 values, copied into the build context under `.tools/`, and extracted at `/cnb`. The final `RUN` layer contains the lifecycle tree so the image remains compatible with pack's lifecycle-image handling.

## Approaches

- **Copy the official OCI image unchanged:** rejected because it retains the upstream distroless base rather than Drycc's managed base.
- **Compile lifecycle from source:** rejected as unnecessary; official release binaries already provide the required implementation and SBOMs.
- **Repackage official release archives on drycc/base:** selected for base-image governance, reproducibility, and compatibility.

## Verification

- Python unit tests prove version/API/legacy labels come from `lifecycle.toml`, including the legacy minimum API selection.
- Stubbed shell tests prove architecture mapping, download URLs, checksum failure behavior, cache reuse, and podman build arguments.
- `make test` runs shellcheck and the complete unit suite.
- The python e2e builds the local lifecycle image and uses it for an untrusted pack build in addition to the existing trusted build.
- Woodpecker builds both native architectures and publishes the manifest using the same pattern as the existing pack images.
