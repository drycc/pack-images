# If DRYCC_REGISTRY is not set, try to populate it from legacy DEV_REGISTRY
DEV_REGISTRY ?= registry.drycc.cc
DRYCC_REGISTRY ?= ${DEV_REGISTRY}
include versions.env
PLATFORM ?= $(shell python3 _scripts/utils.py platform)
ARCH ?= $(shell python3 _scripts/utils.py arch)
PLATFORM_API ?= 0.14
BUILDPACK_API ?= 0.11
LIFECYCLE_VERSION ?= v0.20.18
STACK_ID = drycc-${CODENAME}
BASE_IMAGE ?= ${DRYCC_REGISTRY}/drycc/base:${CODENAME}
STACK_RUN_IMAGE = ${DRYCC_REGISTRY}/drycc/pack:${CODENAME}-${PLATFORM}-${ARCH}
STACK_BUILD_IMAGE = ${DRYCC_REGISTRY}/drycc/pack:${CODENAME}-${PLATFORM}-${ARCH}-build
BUILDPACKS_IMAGE = ${DRYCC_REGISTRY}/drycc/buildpacks:${CODENAME}-${PLATFORM}-${ARCH}
LIFECYCLE_IMAGE = ${DRYCC_REGISTRY}/drycc/lifecycle:${CODENAME}-${PLATFORM}-${ARCH}

SHELLCHECK_PREFIX := podman run --rm -v ${CURDIR}:/workdir -w /workdir ${DRYCC_REGISTRY}/drycc/go-dev shellcheck
SHELL_SCRIPTS = $(shell find "buildpacks" -name '*.sh') $(shell find "rootfs" -name '*.sh') $(wildcard buildpacks/*/bin/*) $(wildcard _tests/*.sh) $(wildcard _scripts/*.sh) $(wildcard bin/*) $(wildcard tests/lib/*.bash) $(wildcard tests/stub/*)

SHELL=/bin/bash -o pipefail

pack:
	@podman build --pull -f Dockerfile.run \
	  --build-arg STACK_ID=${STACK_ID} \
	  --build-arg BASE_IMAGE=${BASE_IMAGE} \
	  -t ${STACK_RUN_IMAGE} .
	@podman build -f Dockerfile.build \
	  --build-arg BASE_IMAGE=${STACK_RUN_IMAGE} \
	  --build-arg PLATFORM_API=${PLATFORM_API} \
	  -t ${STACK_BUILD_IMAGE} .

publish-pack: pack
	@podman push ${STACK_RUN_IMAGE}
	@podman push ${STACK_BUILD_IMAGE}

lifecycle:
	LIFECYCLE_VERSION=${LIFECYCLE_VERSION} ARCH=${ARCH} BASE_IMAGE=${BASE_IMAGE} LIFECYCLE_IMAGE=${LIFECYCLE_IMAGE} \
		bash _scripts/build-lifecycle.sh

publish-lifecycle: lifecycle
	podman push ${LIFECYCLE_IMAGE}

buildpack: versions
	BUILDPACK_API=${BUILDPACK_API} STACK_ID=${STACK_ID} python3 _scripts/utils.py toml buildpacks/go/buildpack.tmpl buildpacks/go/buildpack.toml
	BUILDPACK_API=${BUILDPACK_API} STACK_ID=${STACK_ID} python3 _scripts/utils.py toml buildpacks/java/buildpack.tmpl buildpacks/java/buildpack.toml
	BUILDPACK_API=${BUILDPACK_API} STACK_ID=${STACK_ID} python3 _scripts/utils.py toml buildpacks/node/buildpack.tmpl buildpacks/node/buildpack.toml
	BUILDPACK_API=${BUILDPACK_API} STACK_ID=${STACK_ID} python3 _scripts/utils.py toml buildpacks/php/buildpack.tmpl buildpacks/php/buildpack.toml
	BUILDPACK_API=${BUILDPACK_API} STACK_ID=${STACK_ID} python3 _scripts/utils.py toml buildpacks/python/buildpack.tmpl buildpacks/python/buildpack.toml
	BUILDPACK_API=${BUILDPACK_API} STACK_ID=${STACK_ID} python3 _scripts/utils.py toml buildpacks/ruby/buildpack.tmpl buildpacks/ruby/buildpack.toml
	BUILDPACK_API=${BUILDPACK_API} STACK_ID=${STACK_ID} python3 _scripts/utils.py toml buildpacks/rust/buildpack.tmpl buildpacks/rust/buildpack.toml
	STACK_ID=${STACK_ID} LIFECYCLE_VERSION=${LIFECYCLE_VERSION} STACK_RUN_IMAGE=${STACK_RUN_IMAGE} STACK_BUILD_IMAGE=${STACK_BUILD_IMAGE} \
	    python3 _scripts/utils.py toml builder.toml builder.toml.${PLATFORM}.${ARCH}
	DOCKER_HOST=unix://$(shell podman info -f "{{.Host.RemoteSocket.Path}}") \
		pack builder create ${BUILDPACKS_IMAGE} --config builder.toml.${PLATFORM}.${ARCH} --pull-policy if-not-present
	@rm -rf builder.toml.${PLATFORM}.${ARCH} buildpacks/*/buildpack.toml

publish-buildpack: buildpack
	@podman push ${BUILDPACKS_IMAGE}

publish: publish-pack publish-buildpack

test-style:
	${SHELLCHECK_PREFIX} $(SHELL_SCRIPTS)

test: test-style test-unit

versions:
	bash _scripts/sync-versions.sh

check-versions:
	bash _scripts/check-versions.sh ${CODENAME}

test-unit: versions
	podman build --pull -t pack-images-test -f Dockerfile.test .
	podman run --rm -v ${CURDIR}:/pack pack-images-test /pack/bin/test-unit

test-e2e-harness:
	bash _tests/harness-test.sh

test-e2e: test-e2e-harness
	E2E_PACK_FLAGS=-v PROFILE=core _tests/e2e.sh

test-e2e-extended: test-e2e-harness
	E2E_PACK_FLAGS=-v PROFILE=extended _tests/e2e.sh

.PHONY: lifecycle publish-lifecycle
