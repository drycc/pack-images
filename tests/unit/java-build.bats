#!/usr/bin/env bats
# Tests for buildpacks/java/bin/build — maven/gradle dispatch, wrapper
# fallback and target layer generation.

load '../lib/test_helper'

setup() {
  setup_test
  # repeated builds in one test container: maven_build ln -s ~/.m2 would fail
  # on the second run ("File exists") — production builds see a fresh HOME.
  rm -f "${HOME}/.m2"
  # maven_build/gradle_build copy sources to the fixed /tmp/source path —
  # leftover wrappers from an earlier test would leak into the next build.
  rm -rf /tmp/source
  printf '[[processes]]\n  type = "web"\n' > launch.toml
  cat > "${TEST_TMP_DIR}/plan.toml" <<EOL
[[entries]]
name = "java"

  [entries.metadata]
  version = "17"
EOL
  # record-mode wrappers: real files, logged when the build runs them; they
  # also produce the artifact dirs the real builds would create
  printf '#!/usr/bin/env bash\necho "mvnw $*" >> "${STUB_LOG:?}"\nmkdir -p target\n' > mvnw
  chmod +x mvnw
  printf '#!/usr/bin/env bash\necho "gradlew $*" >> "${STUB_LOG:?}"\nmkdir -p build\n' > gradlew
  chmod +x gradlew
}

teardown() {
  teardown_test
}

run_build() {
  run bash "${REPO_ROOT}/buildpacks/java/bin/build" \
    "${LAYERS_DIR}" "" "${TEST_TMP_DIR}/plan.toml"
}

@test "java build: mvnw only runs the wrapper via maven_build" {
  touch pom.xml
  run_build
  [ "$status" -eq 0 ]
  grep -q '^mvnw clean install -B -DskipTests$' "${STUB_LOG}"
  assert_file_contains "${LAYERS_DIR}/maven.toml" 'launch = false'
}

@test "java build: gradlew only runs the wrapper via gradle_build" {
  rm mvnw
  run_build
  [ "$status" -eq 0 ]
  grep -q '^gradlew clean build -x test --no-daemon$' "${STUB_LOG}"
  assert_file_contains "${LAYERS_DIR}/gradle.toml" 'launch = false'
}

@test "java build: .build-choice forces gradle when both wrappers exist" {
  printf 'gradle\n' > .build-choice
  run_build
  [ "$status" -eq 0 ]
  grep -q '^gradlew clean build -x test --no-daemon$' "${STUB_LOG}"
  ! grep -q '^mvnw ' "${STUB_LOG}"
}

@test "java build: both wrappers without .build-choice default to maven" {
  run_build
  [ "$status" -eq 0 ]
  grep -q '^mvnw clean install -B -DskipTests$' "${STUB_LOG}"
}

@test "java build: pom.xml without wrapper falls back to system mvn" {
  rm mvnw gradlew
  touch pom.xml
  # the stub must leave a build output behind, like the real toolchain
  export STUB_MVN_BEHAVIOR="mkdir -p target"
  run_build
  [ "$status" -eq 0 ]
  grep -q '^mvn clean install -B -DskipTests$' "${STUB_LOG}"
}

@test "java build: non-executable gradlew fails instead of masking the error" {
  # dispatch is existence-based, so mvnw must be absent to reach gradle_build;
  # a broken gradlew must fail the build, not silently fall back to a
  # different toolchain
  rm mvnw
  chmod -x gradlew
  run_build
  [ "$status" -ne 0 ]
  [[ "${output}" == *"Permission denied"* ]]
  ! grep -q '^gradle clean build' "${STUB_LOG}"
}

@test "java build: failing wrapper does not fall back to system maven" {
  # the wrapper exists and runs, but the build itself fails: the real error
  # must surface instead of a second attempt with the system mvn
  printf '#!/usr/bin/env bash\necho "mvnw-building" >> "${STUB_LOG:?}"\nexit 1\n' > mvnw
  rm gradlew
  run_build
  [ "$status" -ne 0 ]
  [ "$(grep -c '^mvnw-building$' "${STUB_LOG}")" -eq 1 ]
  ! grep -q '^mvn clean install' "${STUB_LOG}"
}

@test "java build: no wrapper and no system mvn reports a clear error" {
  rm mvnw gradlew
  touch pom.xml
  # exercise maven_build directly with the stub dir off PATH so `mvn` is
  # genuinely unavailable (removing tests/stub from the full build would also
  # remove init-stack/install-stack and fail earlier for the wrong reason)
  local no_stub_path
  no_stub_path="$(echo "${PATH}" | sed "s|${REPO_ROOT}/tests/stub:||")"
  mkdir -p "${LAYERS_DIR}/target"
  run env PATH="${no_stub_path}" bash "${REPO_ROOT}/buildpacks/java/lib/maven_build" \
    "${LAYERS_DIR}" "${LAYERS_DIR}/target"
  [ "$status" -ne 0 ]
  [[ "${output}" == *"no mvnw and no mvn available"* ]]
}

@test "java build: target layer is build-only launchable output" {
  rm gradlew
  touch pom.xml
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/target.toml" 'cache = false'
  assert_file_contains "${LAYERS_DIR}/target.toml" 'launch = true'
}

@test "java build: target profile copies artifacts at runtime" {
  rm gradlew
  touch pom.xml
  run_build
  [ "$status" -eq 0 ]
  assert_file_contains "${LAYERS_DIR}/target/profile.d/target.sh" 'INIT_STACK'
  assert_file_contains "${LAYERS_DIR}/target/profile.d/target.sh" 'cp -rf'
}

@test "java build: .build-choice whitespace is stripped" {
  printf 'gradle\n\n  \n' > .build-choice
  run_build
  [ "$status" -eq 0 ]
  grep -q '^gradlew clean build -x test --no-daemon$' "${STUB_LOG}"
}
