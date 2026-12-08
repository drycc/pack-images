# pack-images Test Suite Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为 pack-images 建立三层测试体系（style/unit/e2e-smoke），流程完全参照 drycc/controller（Makefile 入口 → Dockerfile.test 容器 → bin/test-unit → Woodpecker CI），并修复 python/java 两个已知 bug。

**Architecture:** 单测层用 bats-core（bash 黑盒测试，stub 命令替身隔离全部外部依赖，无网络）+ unittest（Python）；e2e 层是 podman 原生冒烟（真构建镜像 + 真 `pack build` 最小示例应用 + `podman run` 验证启动），无 kind。CI 上 unit 层守 PR，e2e 分 core（PR）/extended（push/tag/cron）。

**Tech Stack:** bats-core 1.7+（debian bookworm 包）、python3 unittest、shellcheck、podman、pack CLI v0.34+、yj v5.1.0

**Spec:** docs/specs/2026-12-07-test-suite-design.md（设计已在会话中批准：方案 A bats+unittest、全量覆盖、bug 一起修、含 podman 原生 smoke/extended e2e 层、无 kind）

## Global Constraints

- 单测层**零网络**：所有外部命令（apt-get、curl、语言工具链、init-stack、install-stack、scanelp、tini）一律 stub；容器内只允许真实 bash/jq/yj/python3
- 单个单测用例 < 1s；整个 `make test-unit` < 60s
- 不修改现有镜像构建行为，唯一例外：Task 6/7 的两个 bug 修复
- 测试容器基于 `debian:bookworm-slim`（多架构，amd64+arm64 均可）
- yj 版本锁定 v5.1.0（与 Dockerfile.build 一致）
- Makefile 的 `test` target 聚合 `test-style` + `test-unit`（controller 同款结构）
- e2e 镜像 tag 用 `CODENAME=${CODENAME:-e2e}` 隔离，不推送 registry
- e2e 基础镜像 `registry.drycc.cc/drycc/base:${CODENAME}`，允许 `E2E_BASE_IMAGE` 覆盖（PR 环境匿名可拉）
- 每个任务结束 `git commit`，信息用 conventional commits（`test:`/`fix:`/`ci:`）
- 所有新 shell 脚本必须通过现有 `make test-style`（shellcheck）

## Review Focus

1. **stub 泄漏**：被测脚本 source 顺序敏感（`generate-layers.sh` 在 source 时就执行 `apt-update`，`generate_base_layer` 在文件末尾无条件执行）——PATH 注入顺序必须是 `tests/stub` → `rootfs/usr/local/bin` → 系统，且每个用例的 `STUB_LOG` 独立。测试：Task 2/4 的每个用例先断言 `apt-get ... update` 出现在 STUB_LOG（证明 stub 生效而非真实网络调用）。
2. **`eval("%s()" % sys.argv[1])`**（`_scripts/utils.py:28`）：传入不存在的子命令名会抛 NameError；传入任意 Python 表达式会被执行。测试：Task 1 的 `test_dispatch_unknown_command`、`test_dispatch_no_args`。
3. **`tr -d` 字符集误用**（`go/bin/detect:15` 删 `g/o/空格` 三个字符，`python/bin/detect:15` 同类）：`go 1.21` 能工作纯属巧合。测试锁定现状：`go 1.21`→`1.21`；文档标注"不要扩展版本号包含 g/o 字符"。
4. **e2e 的 pack CLI Docker socket 依赖**：`pack builder create` 需要 DOCKER_HOST，podman 下用 `podman info -f "{{.Host.RemoteSocket.Path}}"`（Makefile:43 现有模式）。harness 必须在缺失时给出明确报错。测试：Task 11 harness-test.sh 用假 pack 验证报错路径。
5. **arm64 兼容**：Dockerfile.test 里 yj 二进制按 `dpkg --print-architecture` 选择；bats/stub 与架构无关。测试：Task 11 的 CI 矩阵 amd64+arm64 跑通。

---

### Task 1: 测试基建 + utils.py 单元测试

**Files:**
- Create: `Dockerfile.test`
- Create: `bin/test-unit`
- Create: `tests/lib/test_helper.bash`
- Create: `tests/stub/_stub`（通用 log-only stub 模板）
- Create: `tests/stub/apt-get`、`tests/stub/yj`（见下——yj/jq 用真的，此二者仅作为 stub 目录就位示例，实际 jq/yj 不 stub）
- Create: `tests/unit/test_utils.py`
- Modify: `Makefile`

**Interfaces:**
- Produces（后续所有 bats 任务依赖，精确协议）:
  - `tests/lib/test_helper.bash` 提供：`setup_test`（mktemp -d 建 APP_DIR 与 LAYERS_DIR、`export STUB_LOG="$TEST_TMP_DIR/stub.log"`、PATH 前置 `tests/stub` 与 `rootfs/usr/local/bin`、`export PATH`）、`teardown_test`（rm -rf TEST_TMP_DIR）、`assert_stub_called "<tool> <args-prefix>"`（grep STUB_LOG）、`assert_file_contains <file> <pattern>`
  - stub 协议：`tests/stub/_stub` 读取自身文件名作为工具名，追加 `"<name> $*"` 到 `$STUB_LOG`，然后 `eval "$STUB_<NAME.upper()>_BEHAVIOR"`（可选自定义 bash 片段），默认 exit 0。特化 stub（init-stack/install-stack/scanelp/tini）在 Task 4 定义，各自独立脚本
  - `make test-unit` = `podman build -t pack-images-test -f Dockerfile.test .` + `podman run --rm -v ${CURDIR}:/pack pack-images-test /pack/bin/test-unit`
  - `make test` = `test-style test-unit`
- Consumes: 无（首个任务）

- [ ] **Step 1: 写 Dockerfile.test、bin/test-unit、test_helper.bash、_stub**

`Dockerfile.test`（全文，多架构）:

```dockerfile
FROM debian:bookworm-slim

RUN apt-get update \
  && apt-get install -y --no-install-recommends \
       bats ca-certificates curl jq python3 shellcheck \
  && rm -rf /var/lib/apt/lists/* \
  && case "$(dpkg --print-architecture)" in \
       amd64) yj_arch=amd64 ;; \
       arm64) yj_arch=arm64 ;; \
       *) echo "unsupported arch" && exit 1 ;; \
     esac \
  && curl -fsSL "https://github.com/sclevine/yj/releases/download/v5.1.0/yj-linux-${yj_arch}" \
       -o /usr/local/bin/yj \
  && chmod +x /usr/local/bin/yj

WORKDIR /pack
CMD ["/pack/bin/test-unit"]
```

`bin/test-unit`（全文）:

```bash
#!/usr/bin/env bash
#
# This script is designed to be run inside the test container.
#
set -eou pipefail

cd /pack
echo "--- python unittest ---"
python3 -m unittest discover -s tests/unit -p "test_*.py" -v
echo "--- bats ---"
bats tests/unit/
```

`tests/stub/_stub`（全文，log-only 通用 stub；其他 stub 文件多数是 `ln -s _stub <name>`）:

```bash
#!/usr/bin/env bash
# Generic command stub: logs "name args..." to $STUB_LOG, then runs
# optional custom behavior from $STUB_<NAME>_BEHAVIOR (bash snippet).
set -eou pipefail
name="$(basename "$0")"
printf '%s %s\n' "${name}" "$*" >>"${STUB_LOG:?STUB_LOG is required}"
# shellcheck disable=SC2086
eval "${STUB_$(echo "${name}" | tr '[:lower:]-' '[:upper:]_')_BEHAVIOR:-}"
exit 0
```

`tests/lib/test_helper.bash`（全文）:

```bash
#!/usr/bin/env bash
# Shared helpers for bats tests. Load with: load '../lib/test_helper'

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

setup_test() {
  TEST_TMP_DIR="$(mktemp -d)"
  APP_DIR="${TEST_TMP_DIR}/app"
  LAYERS_DIR="${TEST_TMP_DIR}/layers"
  mkdir -p "${APP_DIR}" "${LAYERS_DIR}"
  export STUB_LOG="${TEST_TMP_DIR}/stub.log"
  : >"${STUB_LOG}"
  export PATH="${REPO_ROOT}/tests/stub:${REPO_ROOT}/rootfs/usr/local/bin:${PATH}"
  cd "${APP_DIR}"
}

teardown_test() {
  rm -rf "${TEST_TMP_DIR}"
}

# assert_stub_called "apt-get -o debug" -> greps STUB_LOG for a line starting with it
assert_stub_called() {
  local pattern="$1"
  grep -q "^${pattern}" "${STUB_LOG}"
}

assert_file_contains() {
  local file="$1" pattern="$2"
  grep -q "${pattern}" "${file}"
}
```

stub 目录就位：`chmod +x` 全部；`cd tests/stub && ln -s _stub apt-get`。

- [ ] **Step 2: 写失败的 utils.py 测试**

`tests/unit/test_utils.py`:

```python
import io
import os
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "_scripts"))

import utils  # noqa: E402


class ArchTest(unittest.TestCase):
    def test_x86_64_maps_to_amd64(self):
        with mock.patch("_platform.machine", return_value="x86_64"):
            self.assertEqual(capture(utils.arch), "amd64")

    def test_aarch64_maps_to_arm64(self):
        with mock.patch("_platform.machine", return_value="aarch64"):
            self.assertEqual(capture(utils.arch), "arm64")

    def test_i686_i386_x86_map_to_386(self):
        for machine in ("i686", "i386", "x86"):
            with self.subTest(machine=machine):
                with mock.patch("_platform.machine", return_value=machine):
                    self.assertEqual(capture(utils.arch), "386")

    def test_unknown_machine_prints_none(self):
        with mock.patch("_platform.machine", return_value="riscv64"):
            self.assertEqual(capture(utils.arch), "None")


class PlatformTest(unittest.TestCase):
    def test_prints_sys_platform(self):
        self.assertEqual(capture(utils.platform), sys.platform)


class TomlTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(self.mktemp())
        self.tpl = self.tmp / "in.toml"
        self.out = self.tmp / "out.toml"

    def mktemp(self):
        import tempfile
        return tempfile.mkdtemp()

    def test_renders_env_placeholders(self):
        self.tpl.write_text('id = "{STACK_ID}"\napi = "{BUILDPACK_API}"\n')
        env = {"STACK_ID": "drycc-test", "BUILDPACK_API": "0.11", "PATH": os.environ["PATH"]}
        with mock.patch.dict(os.environ, env, clear=True):
            run_toml(str(self.tpl), str(self.out))
        self.assertEqual(self.out.read_text(), 'id = "drycc-test"\napi = "0.11"\n')

    def test_missing_env_raises_key_error(self):
        # locks current behavior: str.format(**os.environ) KeyError
        self.tpl.write_text('x = "{NOT_SET_12345}"\n')
        with mock.patch.dict(os.environ, {}, clear=True):
            with self.assertRaises(KeyError):
                run_toml(str(self.tpl), str(self.out))


class DispatchTest(unittest.TestCase):
    """utils.py __main__ uses eval("%s()" % sys.argv[1]) — pin its rough edges."""

    def run_main(self, *argv):
        with mock.patch.object(sys, "argv", ["utils.py", *argv]):
            with self.assertRaises(SystemExit):
                utils  # placeholder, real exec via runpy below

    def test_unknown_command_raises_name_error(self):
        import runpy
        with mock.patch.object(sys, "argv", ["utils.py", "nope"]):
            with self.assertRaises(NameError):
                runpy.run_path(str(REPO_ROOT / "_scripts" / "utils.py"), run_name="__main__")

    def test_no_args_raises_index_error(self):
        import runpy
        with mock.patch.object(sys, "argv", ["utils.py"]):
            with self.assertRaises(IndexError):
                runpy.run_path(str(REPO_ROOT / "_scripts" / "utils.py"), run_name="__main__")


def capture(func):
    buf = io.StringIO()
    with redirect_stdout(buf):
        func()
    return buf.getvalue().strip()


def run_toml(src, dst):
    with mock.patch.object(sys, "argv", ["utils.py", "toml", src, dst]):
        utils.toml()


if __name__ == "__main__":
    unittest.main()
```

注意：`DispatchTest.run_main` 是残留骨架——实现时删掉它，只保留两个用 `runpy` 的真实用例。

- [ ] **Step 3: Makefile 增加 target**

在 `test-style` 之后追加（保持现有内容不动）:

```makefile
test: test-style test-unit

test-unit:
	podman build --pull -t pack-images-test -f Dockerfile.test .
	podman run --rm -v ${CURDIR}:/pack pack-images-test /pack/bin/test-unit
```

- [ ] **Step 4: 构建+运行验证**

Run: `make test-unit`
Expected: python unittest 全 PASS（含 utils 用例），bats 输出 "0 tests"（尚无 .bats 文件，bats 对空目录 exit 0；若 bats 对不存在目录报错，则 `bin/test-unit` 中 bats 行改为 `[ -d tests/unit ] && find tests/unit -name '*.bats' | grep -q . && bats tests/unit/ || true` 的等效判断——优先验证前者）

- [ ] **Step 5: shellcheck 新脚本**

Run: `make test-style`
Expected: PASS（bin/test-unit、tests/stub/_stub、test_helper.bash 若被 find 覆盖）

- [ ] **Step 6: Commit**

```bash
git add Dockerfile.test bin/test-unit tests/ Makefile
git commit -m "test: add bats+unittest scaffolding and utils.py unit tests"
```

---

### Task 2: 七个 detect 脚本的 bats 测试

**Files:**
- Create: `tests/unit/detect.bats`
- Create: `tests/stub/init-stack`（本任务虽不被 detect 使用，但供后续任务；此处仅创建 Task 4 前已需的通用 stub 软链：`ln -s _stub apt-get` 已在 Task 1）

**Interfaces:**
- Consumes: `setup_test`/`teardown_test`/`assert_file_contains`（Task 1）
- Produces: bats 参数化模式——`@test "detect: <lang> ..." { run_detect <lang> ... }`；helper `run_detect <lang> [plan_path]` 直接执行 `${REPO_ROOT}/buildpacks/<lang>/bin/detect`，工作目录是 APP_DIR

- [ ] **Step 1: 写 detect.bats**

参数化结构与用例清单（每个用例一个 `@test`，命名 `detect <lang>: <behavior>`）:

| 语言 | 用例 |
|---|---|
| 全部 7 个 | 无标记文件 → exit 100，plan 文件为空 |
| python | requirements.txt 存在 → exit 0，plan 含 `name = "python"` 与默认版本 `3.11` |
| python | setup.py 存在 → exit 0 |
| python | `.python-version` 为 `python- 3.12 ` → version `3.12`（锁定 tr 字符集清洗现状） |
| go | go.mod 含 `go 1.21` → version `1.21`（锁定 `tr -d 'go '` 现状） |
| node | package.json → 默认 `18`；`.node-version` `node-20` → `20` |
| java | pom.xml → 默认 `17`；`.java-version` 覆盖 |
| php | composer.json → php `8.2` + nginx `1.25.1` 双 provides/requires；`.php-version`/`.nginx-version` 覆盖 |
| ruby | Gemfile → 默认 `3.2`；`.ruby-version` 覆盖 |
| rust | Cargo.toml → 默认 `1`；`.rust-version` 覆盖 |
| go | 追加模式：plan 文件已有其他内容时，detect 输出**追加**到文件尾（`cat >>`），断言旧内容仍在 |

模板（写一个完整示例，其余按表机械生成）:

```bash
#!/usr/bin/env bats

load '../lib/test_helper'

@test "detect python: requirements.txt matches with default version" {
  touch requirements.txt
  run "${REPO_ROOT}/buildpacks/python/bin/detect" "" "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 0 ]
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'name = "python"'
  assert_file_contains "${TEST_TMP_DIR}/plan.toml" 'version = "3.11"'
}

@test "detect python: no marker files exits 100" {
  run "${REPO_ROOT}/buildpacks/python/bin/detect" "" "${TEST_TMP_DIR}/plan.toml"
  [ "$status" -eq 100 ]
  [ ! -s "${TEST_TMP_DIR}/plan.toml" ]
}
```

- [ ] **Step 2: 运行**

Run: `make test-unit`
Expected: 全部 PASS（detect 是现有正确行为，无需改动源码；若有用例失败，先判断是被测脚本 bug 还是测试错误——已知 `tr -d` 系列按现状锁定，禁止修改源码）

- [ ] **Step 3: Commit**

```bash
git add tests/unit/detect.bats
git commit -m "test: cover all seven buildpack detect scripts"
```

---

### Task 3: generate-launch.sh 与 generate-project.sh 测试

**Files:**
- Create: `tests/unit/generate-launch.bats`
- Create: `tests/unit/generate-project.bats`

**Interfaces:**
- Consumes: Task 1 helper；真实 yj/jq（容器内）
- Produces: 无

- [ ] **Step 1: 写 generate-launch.bats**

用例（脚本签名 `generate-launch.sh <layers_dir>`，在 APP_DIR 运行）:

1. `Procfile web: python -m server` → 生成 `${LAYERS_DIR}/launch.toml`，内容含 `type = "web"`、`command = ["launcher"]`、`args = ["python", "-m", "server"]`
2. 多进程 Procfile（web+worker）→ 两个 `[[processes]]` 块
3. 应用自带 `launch.toml`（无 Procfile）→ 原样复制到 layers
4. 两者皆无 → exit 1，stderr 含 "no Procfile and launch.toml"
5. Procfile 优先：两者都存在时用 Procfile（断言 launch.toml 被覆盖，`rm -rf` 行为）
6. args 空格切分边界：`web: cmd "a b"` → 锁定现状 `args = ["cmd", "\"a", "b\""]`（引号内空格被切分——现状 bug，锁定并加 TODO 注释，不修）

- [ ] **Step 2: 写 generate-project.bats**

用例（签名 `generate-project.sh <layers_dir>`）:

1. 生成 `${LAYERS_DIR}/project-metadata.toml`，含 `type = "s3"`
2. uuid 匹配 `uuid=` 且为合法 UUID 格式（grep -E 正则）
3. date 为 ISO-8601 UTC（`[[]]` 匹配 `date="....-..-..T..:..:..+00:00"`）
4. 两次运行 uuid 不同（跑两遍比较）

- [ ] **Step 3: 运行 + Commit**

Run: `make test-unit` → 全 PASS

```bash
git add tests/unit/generate-launch.bats tests/unit/generate-project.bats
git commit -m "test: cover generate-launch.sh and generate-project.sh"
```

---

### Task 4: generate-layers.sh 测试 + 特化 stub

**Files:**
- Create: `tests/unit/generate-layers.bats`
- Create: `tests/stub/install-stack`
- Create: `tests/stub/init-stack`
- Create: `tests/stub/scanelp`
- Create: `tests/stub/tini`

**Interfaces:**
- Consumes: Task 1 helper、_stub 协议
- Produces（Task 6-9 的 build 测试依赖）:
  - `tests/stub/install-stack`：记录调用；`mkdir -p "${LAYERS_DIR}/${STACK_NAME}"` 并写 marker 文件 `${LAYERS_DIR}/${STACK_NAME}/.installed`（模拟下载解压完成）；尊重 `STUB_INSTALL_STACK_EXIT`
  - `tests/stub/init-stack`：`export INIT_STACK=1`、`export DRYCC_APP="${DRYCC_APP:-sample-app}"`，记录调用
  - `tests/stub/scanelp`：输出 `${STUB_SCANELP_DEPS:-libc6}`（多行 deps 供 auto-deps 用例），记录调用
  - `tests/stub/tini`：log-only（launcher 生成的是文件内容，tini stub 仅为完整性）

- [ ] **Step 1: 写四个特化 stub**（每个都是显式脚本而非软链，见 Interfaces 行为；均先写 STUB_LOG 再执行行为）

- [ ] **Step 2: 写 generate-layers.bats**

关键前置认知（写用例必须知道）:
- `source generate-layers.sh <layers_dir>` 时（L4-5）立即触发 `apt-update` → STUB_LOG 必出现 `apt-get -o debug::nolocking=true ... update`
- 文件末尾 L151 无条件执行 `generate_base_layer` → 任何 source 后 `base/` 目录即存在
- `generate_stack_layer <name> <plan_path> <launch>` 依赖真 yj/jq 解析 plan TOML

用例:

1. `source 后触发 apt-update`：assert_stub_called "apt-get"
2. `generate_base_layer`: source 后存在 `base/bin/launcher`，内容含 `export CNB_PLATFORM_API={{CNB_PLATFORM_API}}`（未替换占位符——替换发生在 Dockerfile.build 的 sed）与 `exec tini -g -- /cnb/lifecycle/launcher`
3. `generate_base_layer`: APP_DIR 有 `.build-deps`/`.run-deps` → 复制进 `base/deps/`
4. `generate_base_layer`: `base/profile.d/link.sh` 执行后 `/opt/drycc` 软链指向 LAYERS_DIR（`readlink /opt/drycc`）——容器 root 下可执行；`base.toml` 含 `launch = true`
5. `generate_deps_layer 复用`: 预置 `base/deps/.build-deps`（内容 `zlib1g`）+ 预置 `build-deps.toml`（metadata.version = 该文件 sha256）→ 调 `generate_deps_layer build-deps` 后 STUB_LOG 无 `apt-get ... install`，输出含 "Reusing deps layer"，`build-deps.toml` 仍存在
6. `generate_deps_layer 重建`: 同上但预置 toml 的 version 为过期值 → `apt-install` 被调（STUB_LOG 有 `apt-get ... install --print-uris`）、旧的 deps 目录被删除重建、toml 更新为新 checksum
7. `generate_deps_layer 空 deps 跳过`: `.build-deps` 为空文件 → 输出 "Skip generate build-deps layer"，不建目录
8. `generate_deps_layer metadata 标志`: `build-deps` 的 toml `launch = false`；`run-deps` 的 `launch = true`（`_create_deps_metadata`）
9. `_create_deps_profile`: 重建路径后 `deps/profile.d/deps.sh` 含 `C_INCLUDE_PATH`、`PKG_CONFIG_PATH`（含 `$(uname -m)-linux-gnu` 实际展开值）、`etc/ld.so.conf.d/deps.conf` 存在
10. `generate_stack_layer 下载`: plan 含 `[[requires]] name="python" [requires.metadata] version="3.12"` → STUB_LOG 有 `install-stack python 3.12`，生成的 `python.toml` 含 `version = "3.12"` 与 `launch = true`
11. `generate_stack_layer 复用`: 预置 `python.toml`（metadata.version=3.12）→ 无 install-stack 调用，输出 "Reusing python 3.12"
12. `generate_stack_layer launch=false`: rust 场景 → toml `launch = false`
13. `generate_stack_layer 缺参报错`: 不传参 → exit 1（`:?` 必填）

- [ ] **Step 3: 运行 + Commit**

Run: `make test-unit` → 全 PASS

```bash
git add tests/unit/generate-layers.bats tests/stub/
git commit -m "test: cover generate-layers.sh caching and layer generation"
```

---

### Task 5: apt-utils、install-packages、update-alternatives 测试

**Files:**
- Create: `tests/unit/apt-utils.bats`
- Create: `tests/unit/install-packages.bats`
- Create: `tests/unit/update-alternatives.bats`
- Create: `tests/stub/curl`
- Create: `tests/stub/dpkg`

**Interfaces:**
- Consumes: Task 1/4 helper 与 stub
- Produces: `tests/stub/curl` 特化——`curl -fsSL -o <file> <url>` 时用 `STUB_CURL_BODY` 内容写 `<file>`（模拟下载 .deb）；`tests/stub/dpkg` 特化——`dpkg -e <deb> <dir>` 时按 `STUB_DPKG_CONTROL`（json 或简单文本）生成 `preinst`/`postinst`，`dpkg -x` 时按 `STUB_DPKG_TREE` 解压文件树（含 usr/lib/<triplet>/pkgconfig/x.pc 用例）

- [ ] **Step 1: 写 curl/dpkg 特化 stub**

- [ ] **Step 2: apt-utils.bats 用例**

1. `.sources-list` 存在 → STUB_LOG 的 apt-get 行含 `dir::etc::sourcelist=$(pwd)/.sources-list`
2. 无 `.sources-list` → 含 `/etc/apt/sources.list`
3. `dpkg-install` 完整流程：STUB_DPKG_TREE 提供 `usr/lib/x86_64-linux-gnu/pkgconfig/foo.pc`（内容 `prefix=/usr/lib`）+ `preinst` 脚本 → `APT_INSTALL_DIR=<dir>` 后 `. apt-utils.sh; dpkg-install http://x/foo.deb`：deb 落 cache 目录、`foo.pc` 中 `/usr/lib/` 被改写为 `${APT_INSTALL_DIR}/usr/lib/`、preinst 被执行（preinst 内容写 marker 到 /tmp 验证）
4. `apt-install` 并行：`apt-get install --print-uris` stub 输出（`STUB_APT_GET_BEHAVIOR` echo `'dep1' 'dep2'`）→ STUB_LOG 出现两条 curl 下载（并行后台 + wait）
5. `dpkg-install 缺 APT_INSTALL_DIR` → exit 1（`:?`）

- [ ] **Step 3: install-packages.bats 用例**

1. 参数去重排序：`install-packages zlib1g git zlib1g` + 预置 `BASE_LAYER`（source generate-layers.sh 已建 base）→ `base/deps/.<STACK_NAME>-deps` 内容为排好序的去重列表（`git\nzlib1g`）
2. 缺 LAYERS_DIR/STACK_NAME → exit 1
3. 触发 generate_deps_layer：STUB_LOG 有 `apt-get ... install`（deps 非空时走安装路径）
4. `.sources-list` 兼容：APP_DIR 放 `.sources-list` → apt-get 行含该路径（install-packages → generate-layers → apt-update 链路透传）

- [ ] **Step 4: update-alternatives.bats 用例**

1. `--install <link> <name> <path> <prio>` → `link` 成为指向 `path` 的软链（`readlink` 断言）
2. `--install` 且 ln 失败时透传：link 路径不可写（放在只读目录）→ 调 `/usr/bin/update-alternatives`（容器有真实 dpkg；断言 stderr 非空或 exit != 0，锁定"尝试透传"）
3. 非 `--install` 子命令（`--display foo`）→ exit 0 透传真实 update-alternatives

- [ ] **Step 5: 运行 + Commit**

Run: `make test-unit` → 全 PASS

```bash
git add tests/unit/ tests/stub/
git commit -m "test: cover apt-utils, install-packages, update-alternatives"
```

---

### Task 6: python build 测试 + 修复 PIP_EXTRA_INDEX_URL bug

**Files:**
- Modify: `buildpacks/python/bin/build:33`（bug 修复）
- Create: `tests/unit/python-build.bats`
- Create: `tests/stub/python`
- Create: `tests/stub/pip`（不需要——python stub 统一处理 `-m pip`；见 Interfaces）

**Interfaces:**
- Consumes: Task 4/5 全部 stub
- Produces: `tests/stub/python` 特化——记录调用；`python -m pip <args>` 时若 `STUB_PYTHON_PIP_INSTALL=1` 则模拟成功（记录后 exit 0）；断言 helper 直接 grep STUB_LOG

- [ ] **Step 1: 写失败测试（先锁 bug 的错误行为证明测试有效，随后改断言）**

不采用"先断言错误值"——直接按**修复后**的正确行为写断言，此时测试失败（红），修复源码后转绿。用例:

1. `PIP_EXTRA_INDEX_URL 写入 extra-index-url`：`PIP_INDEX_URL=http://a PIP_EXTRA_INDEX_URL=http://b` 下跑 build → STUB_LOG 有 `python -m pip config set global.extra-index-url http://b`（**当前源码产生 http://a，失败**）
2. `profile.d/pip.sh 双配置`：生成的 `python/profile.d/pip.sh` 同时含 index-url 与 extra-index-url 两行，各配对正确的 URL
3. `PIP_INDEX_URL 未设置时不写 pip.sh`：`python/profile.d/pip.sh` 不存在
4. `requirements 缓存复用`：预置 requirements.txt + requirements.toml（version=当前 sha256）→ STUB_LOG 无 `pip install`，输出 "Reusing requirements"，仍写 toml
5. `requirements 变更重装`：过期 toml → `pip install -r requirements.txt` 被调、`scanelp python → base/deps/.auto-deps`（STUB_SCANELP_DEPS=libc6）、随后 `generate_deps_layer auto-deps` 走安装路径、requirements.toml 更新
6. `generate_stack_layer python`：plan 版本 3.12 → install-stack python 3.12 被调、init-stack 被 source（STUB_LOG 有 init-stack）
7. `project-metadata 生成`：`layers/project-metadata.toml` 存在（generate-project.sh 被调）
8. `末尾 generate-launch`：APP_DIR 有 launch.toml → `layers/launch.toml` 存在（build 正常结束）；无 Procfile/launch.toml → build exit 1

build 测试的调用方式（每个用例同一前置）:

```bash
run_build() {
  # APP_DIR holds app files; plan written by test
  run bash "${REPO_ROOT}/buildpacks/python/bin/build" "${LAYERS_DIR}" "" "${TEST_TMP_DIR}/plan.toml"
}
```

- [ ] **Step 2: 运行验证用例 1 失败**

Run: `make test-unit`
Expected: `detect`/旧用例 PASS，python-build 用例 1、2 FAIL（STUB_LOG 显示 `global.extra-index-url http://a`）

- [ ] **Step 3: 修复 buildpacks/python/bin/build:33**

`"${PIP_INDEX_URL}"` → `"${PIP_EXTRA_INDEX_URL}"`（仅此一处，L33）

- [ ] **Step 4: 运行验证全绿**

Run: `make test-unit` → 全 PASS

- [ ] **Step 5: Commit**

```bash
git add buildpacks/python/bin/build tests/unit/python-build.bats tests/stub/python
git commit -m "fix(python): write PIP_EXTRA_INDEX_URL to pip extra-index-url; add build tests"
```

---

### Task 7: java build 测试 + 无 wrapper 回退系统 mvn/gradle

**Files:**
- Modify: `buildpacks/java/lib/maven_build`
- Modify: `buildpacks/java/lib/gradle_build`
- Create: `tests/unit/java-build.bats`
- Create: `tests/stub/mvn`
- Create: `tests/stub/gradle`

**Interfaces:**
- Consumes: Task 4/5 stub
- Produces: `tests/stub/mvn`、`tests/stub/gradle`：log-only（软链 _stub），断言被调用即代表回退路径生效

- [ ] **Step 1: 写失败测试**

bug 行为说明（精读结论）：`java/bin/build` 的 `.build-choice` 分派自洽；真 bug 是 detect 允许 `pom.xml`-only（无 mvnw）应用进入 build，而 `lib/maven_build:11` 硬编码 `bash mvnw`，`lib/gradle_build:11` 硬编码 `./gradlew`——无 wrapper 时构建必败。修复：wrapper 存在用 wrapper，否则用系统 `mvn`/`gradle`。

用例:

1. `mvnw only → maven_build`: 触碰 mvnw → STUB_LOG 无 mvn/gradle 系统调用（maven_build 内部跑 `bash mvnw`——mvnw 是假文件会失败！因此用例断言级别调整为：`maven_build` 脚本被调用成功需要 mvnw 可执行。方案：测试中 mvnw 内容写成 stub 味道的真脚本 `#!/usr/bin/env bash\necho "mvnw $*" >> $STUB_LOG`）→ STUB_LOG 有 `mvnw clean install -B -DskipTests`、`maven.toml` 存在 `launch = false`
2. `gradlew only → gradle_build`: 同理 gradlew 为记录脚本 → STUB_LOG 有 `gradlew clean build -x test --no-daemon`、`gradle.toml` 存在
3. `mvnw+gradlew + .build-choice=gradle → gradle 路径`
4. `mvnw+gradlew 无 .build-choice → 默认 maven`
5. `pom.xml only（无 wrapper）→ 系统 mvn`: 触碰 pom.xml → STUB_LOG 有 `mvn clean install -B -DskipTests`（**当前失败：bash mvnw 报文件不存在**）
6. `build.gradle only（无 gradlew）→ 系统 gradle`: STUB_LOG 有 `gradle clean build -x test --no-daemon`
7. `target.toml`: `cache = false, launch = true`
8. `profile.d/target.sh`: 含运行期拷贝逻辑（`INIT_STACK` 判断 + `cp -rf`）
9. `.build-choice 含空白`（`gradle\n`）→ 正确剥离选 gradle

- [ ] **Step 2: 运行验证用例 5、6 失败**

Run: `make test-unit` → 用例 5/6 FAIL，其余 PASS

- [ ] **Step 3: 修复 maven_build/gradle_build**

`lib/maven_build` L11:
```bash
&& bash mvnw clean install -B -DskipTests \
```
→
```bash
&& { [ -f mvnw ] && bash mvnw clean install -B -DskipTests || mvn clean install -B -DskipTests; } \
```
`lib/gradle_build` L11 同理: `[ -f gradlew ] && ./gradlew clean build -x test --no-daemon || gradle clean build -x test --no-daemon`（保持 `&& \` 链语义）

- [ ] **Step 4: 运行验证全绿 + Commit**

Run: `make test-unit` → 全 PASS

```bash
git add buildpacks/java/lib/ tests/unit/java-build.bats tests/stub/
git commit -m "fix(java): fall back to system mvn/gradle when wrapper missing; add build tests"
```

---

### Task 8: go/node/ruby/rust build 测试

**Files:**
- Create: `tests/unit/go-build.bats`
- Create: `tests/unit/node-build.bats`
- Create: `tests/unit/ruby-build.bats`
- Create: `tests/unit/rust-build.bats`
- Create: `tests/stub/go`、`tests/stub/npm`、`tests/stub/bundle`、`tests/stub/cargo`

**Interfaces:**
- Consumes: Task 4/5 stub
- Produces: 四个语言工具链 stub 均为 log-only 软链；go 用例中 `DRYCC_APP` 由 init-stack stub 提供（sample-app）

- [ ] **Step 1: go-build.bats 用例**

1. `go mod vendor + go build 被调`: go.mod + main.go（假文件即可，go stub 不真编译）→ STUB_LOG 有 `go mod vendor` 与 `go build -o ${LAYERS_DIR}/target/bin/sample-app -v .`
2. `source 目录清理`: 构建后 `target/source` 不存在（L33 rm -rf）
3. `target.toml`: `cache = true, launch = true`
4. `profile.d/target.sh`: 含 `export PATH="${LAYERS_DIR}/target/bin`
5. `stack launch=false`: plan 里 go 1.21 → `go.toml` 的 `launch = false`
6. `末尾 generate-launch`: APP_DIR 放 Procfile → layers/launch.toml 生成

- [ ] **Step 2: node-build.bats 用例**

1. `npm install 在 node_modules 层执行`: package.json → STUB_LOG 有 `npm install`；`node_modules/package.json` 副本存在
2. `缓存复用`: package.json + node_modules.toml（sha256 匹配）→ 无 npm install，输出 "Reusing package.json"
3. `scripts.build 触发 npm run build`: package.json 含 `{"scripts":{"build":"x"}}` → `npm run build` 被调
4. `无 scripts.build 不触发`
5. `copy_node_modules.sh 运行期守卫`: profile.d 内容含 `INIT_STACK` 判断与 `cp -rf`
6. `node_modules.toml metadata`: version=package.json sha256

- [ ] **Step 3: ruby-build.bats 用例**

1. `bundle config 与 install`: Gemfile+Gemfile.lock → STUB_LOG 有 `bundle config --local path`、`bundle config --local bin`、`bundle install`
2. `Gemfile.lock 缓存复用`: toml sha256 匹配 → 无 bundle install，输出 "Reusing gems"
3. `scanelp → auto-deps`: 安装路径下 `base/deps/.auto-deps` 内容 = STUB_SCANELP_DEPS
4. `BUNDLE_APP_CONFIG`: `bundler/profile.d/bundle.sh` 含 `export BUNDLE_APP_CONFIG=${LAYERS_DIR}/bundler`
5. `bundler.toml`: version=Gemfile.lock sha256、launch=true

- [ ] **Step 4: rust-build.bats 用例**

1. `cargo build --release + CARGO_HOME`: Cargo.toml → STUB_LOG 有 `cargo build --release`；构建命令在 /tmp/source 执行（CARGO_HOME=cargo 层——通过 rust build 内 export，测试以 STUB_LOG 记录的环境验证：cargo stub 额外记录 `$CARGO_HOME`，断言其值为 `${LAYERS_DIR}/cargo`）
2. `产物拷贝`: rust stub 之外，build 脚本用 find 拷可执行文件——在 /tmp/source/target/release 放置可执行假产物（cargo stub 行为里创建）→ 断言 `target/release/` 收到该文件
3. `cargo.toml 层标志`: `cargo.toml`（层文件）`launch = false`、`target.toml` `launch = true`
4. `.cargo/config 拷贝`: APP_DIR 放 `.cargo/config` → `/opt/drycc/rust/config` 存在（依赖 link.sh 已建 /opt/drycc → LAYERS_DIR；断言 LAYERS_DIR/rust/config）
5. `copy_target.sh 运行期守卫`

- [ ] **Step 5: 运行 + Commit**

Run: `make test-unit` → 全 PASS

```bash
git add tests/unit/ tests/stub/
git commit -m "test: cover go, node, ruby, rust buildpack build scripts"
```

---

### Task 9: php build 与 install-extensions 测试

**Files:**
- Create: `tests/unit/php-build.bats`
- Create: `tests/unit/php-install-extensions.bats`
- Create: `tests/stub/pecl`
- Create: `tests/stub/composer`
- Create: `tests/stub/php-ext-configure`
- Create: `tests/stub/php-ext-install`
- Create: `tests/stub/php-ext-enable`

**Interfaces:**
- Consumes: Task 4/5 stub
- Produces: 上述 stub 均为 log-only 软链；`php-config`、`phpize`、`php-entrypoint` 不直接测（依赖 autotools 链重、价值低），由 shellcheck + e2e 层覆盖——这是设计时的明确取舍

- [ ] **Step 1: php-install-extensions.bats（独立单测 install-extensions）**

前置：`export php_layer_dir=${LAYERS_DIR}/php`、APP_DIR 放 extensions.json。用例:

1. `builtin 分派`: extensions.json `{"builtin":["opcache"],"pecl":[],"urls":[]}` → STUB_LOG 有 `php-ext-configure opcache --with-php-config=${php_layer_dir}/bin/php-config` 与 `php-ext-install`（含 `INSTALL_ROOT` 语义——stub 记录 env 需在 stub 里 echo 环境：php-ext-install 特化记录 `$INSTALL_ROOT`）
2. `已存在跳过`: 预置 `${php_layer_dir}/ext/opcache.so` → 无 php-ext-configure 调用
3. `pecl 分派`: `{"pecl":["redis-5.3.7"],...}` → `pecl install redis-5.3.7` + `php-ext-enable redis`（awk -F- 取名）
4. `urls 分派`: `{"urls":["https://pecl.example/x/apcu-5.1.21.tgz"],...}` → curl stub 提供 STUB_CURL_BODY 为空 tar（用 `tar cf` 预制二进制内容困难——改为 STUB_CURL_BEHAVIOR 复制本地预制的 tgz fixture 到目标文件；fixture 在测试 setup 中用真 tar 打包临时目录生成）→ `php-ext-configure`/`php-ext-install` 收到解压路径、清理后 tar 与 tmp 目录不存在
5. `ext_name 提取`: `redis-5.3.7` → enable 参数 `redis`（第 3 用例断言覆盖）

- [ ] **Step 2: php-build.bats**

php build 依赖重（双栈、pecl config-set、composer、nginx config），采用"分派+文件产物"断言。用例:

1. `php+nginx 双栈安装`: plan 含 php 8.2 + nginx 1.25.1 → STUB_LOG 有 `install-stack php 8.2` 与 `install-stack nginx 1.25.1`
2. `nginx.toml/php.toml 生成`: 均 `launch = true`
3. `extensions.json 缓存`: extensions.json + extensions.toml（sha256 匹配）→ install-extensions 不被调（STUB_LOG 无 pecl/php-ext）
4. `extensions.json 变更安装`: 过期 toml → `install-extensions` 执行（php-ext/pecl 出现）
5. `composer 层`: composer.json → STUB_LOG 有 `composer install`；`composer/profile.d/composer.sh` 含 COMPOSER_HOME/COMPOSER_VENDOR_DIR；composer.toml version=sha256
6. `composer 缓存复用`: toml 匹配 → 无 composer install
7. `php-nginx-fpm 生成`: `php/bin/php-nginx-fpm` 可执行，内容含 `@ROOT@`/`@PORT@` sed 替换与 `php-fpm`/`nginx` 启动命令
8. `launch.toml`: APP_DIR 放 Procfile → layers/launch.toml 生成

- [ ] **Step 3: 运行 + Commit**

Run: `make test-unit` → 全 PASS

```bash
git add tests/unit/php-*.bats tests/stub/
git commit -m "test: cover php build and install-extensions dispatch"
```

---

### Task 10: Woodpecker unit CI 更新

**Files:**
- Modify: `.woodpecker/test-linux.yml:14`

**Interfaces:**
- Consumes: `make test`（Task 1）
- Produces: CI 上 `make test`（amd64+arm64 矩阵）

- [ ] **Step 1: test-linux.yml 的 commands 从 `make test-style` 改为 `make test`**

- [ ] **Step 2: 本地模拟验证**

Run: `make test`
Expected: shellcheck + 单测全绿

- [ ] **Step 3: Commit**

```bash
git add .woodpecker/test-linux.yml
git commit -m "ci: run unit tests alongside style checks"
```

---

### Task 11: e2e 冒烟层（harness + 示例应用）

**Files:**
- Create: `_tests/lib.sh`
- Create: `_tests/e2e.sh`
- Create: `_tests/harness-test.sh`
- Create: `_tests/apps/python/{requirements.txt,Procfile}`
- Create: `_tests/apps/node/{package.json,Procfile}`
- Create: `_tests/apps/go/{go.mod,main.go,Procfile}`
- Create: `_tests/apps/java/{pom.xml,Procfile}`
- Create: `_tests/apps/ruby/{Gemfile,Procfile}`
- Create: `_tests/apps/rust/{Cargo.toml,src/main.rs,Procfile}`
- Create: `_tests/apps/php/{index.php,composer.json,Procfile}`
- Create: `_tests/README.md`
- Modify: `Makefile`

**Interfaces:**
- Consumes: Makefile 现有 `pack`/`buildpack` target 的行为（不修改它们）
- Produces:
  - `_tests/e2e.sh`：`PROFILE=${PROFILE:-core}`；`CORE_LANGS=(python)`、`EXTENDED_LANGS=(python node go java ruby rust php)`；`ensure_podman_socket`（`podman info -f "{{.Host.RemoteSocket.Path}}"` → export DOCKER_HOST，失败即报错退出）、`ensure_pack`（which pack 失败则下载 v0.34.1 到 $TEST_TMP_DIR/bin）、`build_stack`（CODENAME=${CODENAME:-e2e} DRYCC_REGISTRY=localhost/e2e 下执行 make pack 的等效 podman build 序列）、`build_builder`（pack builder create）、`test_app <lang>`（cd _tests/apps/<lang> → pack build → podman run 断言输出）
  - `make test-e2e-harness` / `test-e2e`（PROFILE=core）/ `test-e2e-extended`（PROFILE=extended）
  - harness-test.sh：用假 podman/pack 可执行（记录调用、可编程 exit code）离线验证 e2e.sh 的编排逻辑：core 只跑 python、extended 跑 7 个、pack 缺失报错路径、socket 检测失败报错路径、app 失败时输出诊断并停止

- [ ] **Step 1: 写 7 个示例应用**（每个最小可构建，Procfile 的命令打印可断言的输出）

python: `requirements.txt` 空文件；`Procfile`: `web: python -V`
node: `package.json` `{"name":"e2e","version":"1.0.0","scripts":{}}`；`Procfile`: `web: node -v`
go: `go.mod` `module e2e\n\ngo 1.21` + `main.go` 打印 `go e2e ok`；`Procfile`: `web: ./target/bin/sample-app`
java: 最小 pom.xml（maven-jar-plugin manifest mainClass）+ Hello.java；`Procfile`: `web: java -jar target/e2e.jar`（mvnw 不放——顺带覆盖 Task 7 修复的系统 mvn 回退路径）
ruby: `Gemfile` `source 'https://rubygems.org'\ngem 'rack'`；`Procfile`: `web: ruby -v`
rust: Cargo.toml + main.rs 打印 `rust e2e ok`；`Procfile`: `web: ./target/release/e2e`
php: `index.php` `<?php echo "php e2e ok";` + `composer.json` `{}`；`Procfile`: `web: php index.php`

- [ ] **Step 2: 写 _tests/lib.sh 与 _tests/e2e.sh**

lib.sh 要点：`log()`/`fail()`（红色输出 + ERR trap 诊断：打印最后 50 行日志文件）、每语言独立日志文件 `${TEST_TMP_DIR}/<lang>.log`、`set -Eeuo pipefail`。
e2e.sh 编排（参照 controller-e2e.sh 的场景注册思路但保持简单——顺序循环即可）:

```bash
CORE_LANGS=(python)
EXTENDED_LANGS=(python node go java ruby rust php)
# PROFILE 决定数组；build_stack 与 build_builder 只执行一次；
# for lang: test_app "$lang" || { fail; exit 1; }
```

`test_app <lang>`: `pack build e2e-$lang --path apps/$lang --builder $BUILDER --pull-policy=if-not-present` 成功后 `podman run --rm e2e-$lang` 输出非空且包含该语言 marker（如 "e2e ok"）。

- [ ] **Step 3: 写 harness-test.sh（离线，先于 e2e.sh 联调运行）**

在 mktemp 目录生成假 `podman`（响应 `info -f` 与 `run`，记录调用）、假 `pack`（记录 `builder create`/`build`，`STUB_FAIL=<lang>` 时 exit 1），PATH 注入后 source e2e.sh 的函数并逐 scenario 断言（注册制与 controller `_tests/e2e-harness-test.sh` 同款思路）。用例:

1. core profile → 只调用 test_app python（pack build 调用次数=1）
2. extended → 7 次
3. pack 缺失 → ensure_pack 触发下载路径（假 curl）或明确报错退出
4. podman socket 检测失败 → 报 "cannot locate podman socket" 且 exit 1
5. test_app python 失败 → 输出诊断（日志尾部）且整体 exit 1

- [ ] **Step 4: Makefile target + README**

```makefile
test-e2e-harness:
	bash _tests/harness-test.sh

test-e2e: test-e2e-harness
	PROFILE=core _tests/e2e.sh

test-e2e-extended: test-e2e-harness
	PROFILE=extended _tests/e2e.sh
```

`_tests/README.md`：profile 说明、环境要求（podman、pack、可拉取 drycc/base）、`E2E_BASE_IMAGE`/`CODENAME` 覆盖、已知限制（需要网络；CI exec runner 需 podman socket）。

- [ ] **Step 5: 联调（需要网络，本任务首次允许真实构建）**

Run: `make test-e2e`
Expected: python 应用 pack build 成功、podman run 输出 Python 版本串；随后 `make test-e2e-extended` 7 语言全绿（本机跑一次作为交付验证；CI 上由 Task 12 接管）

- [ ] **Step 6: shellcheck + Commit**

Run: `make test-style` → PASS

```bash
git add _tests/ Makefile
git commit -m "test: add podman-native e2e smoke harness with per-language sample apps"
```

---

### Task 12: e2e CI pipeline + AGENTS.md 测试规约

**Files:**
- Create: `.woodpecker/e2e-linux.yml`
- Create: `AGENTS.md`

**Interfaces:**
- Consumes: `make test-e2e` / `test-e2e-extended`（Task 11）
- Produces: PR→smoke、push/tag/cron→extended 的独立 pipeline；后续贡献规约文档

- [ ] **Step 1: .woodpecker/e2e-linux.yml**

```yaml
matrix:
  platform:
  - linux/amd64
  - linux/arm64

labels:
  type: exec
  platform: ${platform}

depends_on:
- test-linux

steps:
- name: e2e-smoke
  commands:
  - make test-e2e
  when:
    event: [pull_request]

- name: e2e-extended
  commands:
  - make test-e2e-extended
  when:
    event: [push, tag, cron]
```

- [ ] **Step 2: AGENTS.md**（参照 controller 的做法把测试写成硬性规则，简短）

内容要点：改任何 `rootfs/usr/local/bin`、`buildpacks/*/bin`、`_scripts` 的行为必须同步 `tests/unit/` 用例；新 buildpack 必须带 detect+build 用例与 `_tests/apps/<lang>/` 示例；跑 `make test` 与 `make test-e2e-extended` 通过才算完成。

- [ ] **Step 3: Commit**

```bash
git add .woodpecker/e2e-linux.yml AGENTS.md
git commit -m "ci: add e2e smoke/extended pipelines and testing conventions"
```

---

## Self-Review

**Spec coverage:** 设计的全部条目均已映射——utils.py（T1）、7×detect（T2）、generate-launch/project（T3）、generate-layers（T4）、apt-utils/install-packages/update-alternatives（T5）、python+bug（T6）、java+bug（T7）、go/node/ruby/rust（T8）、php 全量（T9，php-config/phpize 明确取舍为由 shellcheck+e2e 覆盖）、CI（T10）、smoke/extended e2e（T11-12）、bats+unittest 框架与容器化流程（T1）。无缺口。

**Step scan:** 每步单一动作（写用例表→运行→修→运行→commit）；bats 用例以清单+一个完整模板表达，不含逐字全文（机械重复不写）；stub 协议在 Interfaces 精确锁定。

**Type consistency:** stub 协议（STUB_LOG/STUB_<NAME>_BEHAVIOR）、helper 名（setup_test/teardown_test/assert_stub_called/assert_file_contains）、路径（TEST_TMP_DIR/APP_DIR/LAYERS_DIR）、run_build 调用式在 T1 定义、T2-T9 一致引用；Makefile target 名与 controller 同款（test/test-unit/test-e2e/test-e2e-extended）。

**Review Focus:** 5 项均有归属——stub 泄漏（T2/T4 用例 1）、eval 边界（T1 DispatchTest）、tr 字符集现状（T2 go/python 用例 + 禁止修改约束）、pack socket（T11 harness 用例 4）、arm64（T1 Dockerfile case + T12 矩阵）。

**Proportion:** 计划 ~600 行，为测试代码量的骨架而非全文（bats 全文预计 1500+ 行），比例合理。
