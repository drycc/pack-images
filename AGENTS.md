# pack-images

> Component of the Drycc Workflow platform. `../workflow/AGENTS.md` defines
> the platform-wide rules — Language, commit format, design and test
> discipline, the Controller API contract, CI-injected build variables
> (DEV_REGISTRY/CODENAME), and the integration architecture — and they
> apply in full here. This file adds only the rules specific to this
> repository; update it in the same commit that changes them.

Drycc CNB (Cloud Native Buildpacks) base images: `drycc/pack` (run),
`drycc/pack:*-build` (build) and `drycc/buildpacks` (builder), consumed via
`pack build myapp --builder drycc/buildpacks:<codename>`.

## Testing

Three layers, mirroring `drycc/controller`'s pipeline structure:

| Command | What | Where |
|---|---|---|
| `make test-style` | shellcheck over all buildpack/rootfs scripts | container |
| `make test-unit` | bats + unittest, fully stubbed (no network, <1min) | `Dockerfile.test` container |
| `make test-e2e` | build images + `pack build` python sample + run it (core) | local podman |
| `make test-e2e-extended` | same for all seven languages | local podman |

`make test` runs style + unit. CI runs `make test` on every push/PR; e2e
smoke runs in its own Woodpecker pipeline (see `_tests/README.md`).

## Default runtime versions

`versions.env` is the single source of truth for the default runtime
versions (python/go/node/java/ruby/rust/php + nginx). Edit defaults there,
never in the detect scripts:

- `make versions` (run automatically by `make buildpack`/`make test-unit`)
  materializes git-ignored `buildpacks/<lang>/default-version` files that
  the detect scripts read, falling back to their built-in value if absent.
- `make check-versions CODENAME=<codename> DEV_REGISTRY=<registry>` verifies
  every default exists on `download.drycc.cc` for that codename
  (network-bound; manual or scheduled). The OS flavour is read from the base
  image's own `/etc/os-release`.
- e2e sample apps carry no version files, so `make test-e2e*` exercises the
  same defaults.

## Conventions

- Unit tests live in `tests/unit/` (`*.bats` for shell, `test_*.py` for
  python). External commands are replaced by stubs from `tests/stub/`
  (protocol: log `"<name> <args>"` to `$STUB_LOG`, optional
  `STUB_<NAME>_BEHAVIOR` snippet; source-only scripts like `init-stack`
  must not `exit`).
- When changing behavior of `rootfs/usr/local/bin/*`, `buildpacks/*/bin/*`
  or `_scripts/`, update the matching unit tests in the same change.
- A new buildpack needs detect + build unit tests and a minimal sample app
  under `_tests/apps/<lang>/` so `make test-e2e-extended` covers it.
- Work is complete when `make test` passes and the affected languages pass
  `make test-e2e-extended` / `E2E_ONLY=<lang> make test-e2e`. Runtime
  tarballs are published per codename on `download.drycc.cc`; when the local
  environment lacks one, verify the other languages and report the gap
  (Verification Honesty in `../workflow/AGENTS.md`).
- Some unit tests mutate global state and need root: `generate-layers` tests
  write `/opt/drycc` and `/etc/ld.so.conf.d`, java tests use `/tmp/source`
  and `~/.m2`. Run them in the test container (`make test-unit`); do not run
  `bats tests/unit` in parallel on a host.
- Two known quirks are pinned by tests, not fixed: the `tr -d` charset
  version stripping in `go`/`python` detect, and `generate-launch.sh`
  splitting quoted args on spaces.
