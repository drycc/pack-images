# e2e smoke tests

Podman-native smoke layer: builds the run/build stack images and the CNB
builder once, then `pack build`s a minimal sample app per language and runs
its Procfile start command, asserting it prints `<lang> e2e ok`.

No kind, no cluster — this project's runtime surface is podman + the pack CLI.

## Profiles

| Profile | Languages | Used for |
|---|---|---|
| `core` | python trusted + untrusted lifecycle-image build | PR gate (`make test-e2e`) |
| `extended` | all seven languages trusted, plus python untrusted | push/tag/cron (`make test-e2e-extended`) |

## Environment

`CODENAME` and `DEV_REGISTRY` are **required** — Woodpecker injects them as
secrets in CI; locally pass them explicitly (they are never defaulted):

```
CODENAME=trixie DEV_REGISTRY=registry.drycc.cc make test-e2e
CODENAME=trixie DEV_REGISTRY=registry.drycc.cc make test-e2e-extended
```

- podman running locally; the harness resolves the podman socket into
  `DOCKER_HOST` for the pack CLI (which speaks the Docker API).
- `pack` CLI; if missing, the harness downloads v0.40.11 into a temp dir.
- Network access: base image pulls, runtime downloads (install-stack) and
  language dependencies (PyPI/rubygems/Maven Central/crates.io).
- The base image is `${DEV_REGISTRY}/drycc/base:${CODENAME}`; `E2E_BASE_IMAGE`
  may override the full reference, but `DEV_REGISTRY` is still required.

## Overrides

```
E2E_BASE_IMAGE=...        # full base image reference override
E2E_REGISTRY=...          # local image tag prefix (default: localhost:5000/e2e)
E2E_CLEAR_CACHE=1         # force a full rebuild (use after versions.env bumps)
E2E_BUILD_TIMEOUT=0       # per-language pack build timeout (0 = no limit)
E2E_PACK_FLAGS=-v         # extra pack flags (make test-e2e* passes -v)
PROFILE=core|extended     # scenario set
E2E_ONLY=<lang>           # run a single language regardless of PROFILE
```

## Layout

- `e2e.sh` — orchestration (also a library: `harness-test.sh` sources it)
- `harness-test.sh` — offline self-test of the orchestration with fake
  podman/pack (runs as part of `make test-e2e*` and needs no network)
- `apps/<lang>/` — minimal buildable sample apps; every Procfile command
  prints `<lang> e2e ok`

## How images flow

The harness also builds the native lifecycle image and runs the first selected
language (python in normal profiles) once without `--trust-builder`, passing
that image through `--lifecycle-image` and using `--pull-policy never` so the
local-only test does not resolve platform digests through a registry. This
verifies the untrusted analyze/restore/export path in addition to the existing
trusted creator path.

`pack build` saves each app image to the local container daemon, and the run
check starts it with podman. pack's image save goes through podman's
docker-compatible API; the e2e script runs its own
`podman system service --time=0` (the system socket closes idle API
connections) and tees pack's output into the pipeline log.

## Known limits

- The e2e scripts run their own `podman system service --time=0` socket. The
  system socket closes idle docker-API connections and pack uploads large
  image export streams through that API, so the server would drop them
  mid-flight ("server closed idle connection" / "io: read/write on closed
  pipe"). A leftover socket file from an earlier run is pinged before reuse.
- Slow (minutes per language): image builds plus runtime downloads. Pack
  layer caches make repeated runs fast; clear them after a `versions.env`
  bump with `E2E_CLEAR_CACHE=1`.
- The java sample app is a single zero-dependency Hello.java (no maven
  plugins beyond the default jar packaging).
- Needs a podman socket on exec runners (CI) — no rootless-in-rootless.
- Runtime tarballs come from `download.drycc.cc/stacks/<name>/...` and are
  published per codename; `make check-versions CODENAME=<codename>` reports
  any default that is missing before the smoke run turns red.
- The Procfile commands avoid quoted arguments with spaces: the current
  `generate-launch.sh` splits args on every space (pinned by unit tests).
- The run assertion executes the Procfile command through the launcher
  entrypoint explicitly, because the project's `launch.toml` lives at
  `<layers>/launch.toml` rather than the per-buildpack path the lifecycle
  negotiates for a default process (behavior pinned by unit tests).
