# pack-images 测试体系设计

日期：2026-12-07　状态：已批准（会话中确认）

## 意图

pack-images 目前只有 shellcheck（`make test-style`），零行为测试。参照 `../controller`（drycc/controller）的测试流程建立测试体系：**Makefile 统一入口 → Dockerfile.test 容器化运行 → bin/test-unit 脚本 → Woodpecker CI**，本地与 CI 跑完全相同的命令。

## 决策记录

| 决策点 | 结论 | 理由 |
|---|---|---|
| 测试框架 | **bats-core + unittest（方案 A）** | bash 测试标准框架，每用例子 shell 隔离、TAP 输出；controller 流程照搬 |
| 疑似 bug | **这次一起修** | python L33 `PIP_INDEX_URL` 误写（明确）；java 无 wrapper 必败（精读后修正结论：`.build-choice` 分派自洽，真 bug 是 `lib/maven_build:11` 硬编码 `bash mvnw`） |
| 覆盖范围 | **全部一次到位** | 含 php；`php-config`/`phpize`/`php-entrypoint` 例外——依赖 autotools 链重、直接测试价值低，由 shellcheck + e2e 覆盖 |
| e2e | **podman 原生冒烟层，无 kind** | kind 用于测跑在 k8s 里的软件，pack-images 不进 k8s；但"镜像装不出来/应用起不来"类回归只有真构建能抓，故保留 smoke（PR）/extended（push/tag/cron）分层 |

## 目标 / 非目标 / 反目标

- **目标**：`_scripts/utils.py` + 7 个 buildpack 的 detect/build + `rootfs/usr/local/bin/` 全部共享脚本 + php install-extensions 有自动化测试；`make test` 一键运行；修复两个 bug 并用测试锁定
- **非目标**：kind/pack build 全链路进 CI 的重量级 e2e 平台化；bash 行覆盖率（kcov）；`Builder.php`（上游 PEAR 拷贝）
- **反目标**：单测层任何测试依赖外网；单个单测用例超秒级

## 层次结构

```
test-style        shellcheck（现有，不动）
test-unit         bats + unittest，容器内，stub 隔离一切外部命令，PR 门禁
test-e2e          podman 原生：真构建 run/build/builder 镜像 + pack build 示例应用 + podman run 验证
  core            1 个语言（python），PR 门禁
  extended        7 个语言全量，push/tag/cron
```

## 目录布局

```
Dockerfile.test          debian:bookworm-slim + bats/shellcheck/python3/jq/yj(v5.1.0)
bin/test-unit            容器内入口
tests/lib/test_helper.bash  setup_test/teardown_test/assert_stub_called/...
tests/stub/              命令替身：_stub 通用模板 + init-stack/install-stack/scanelp/tini/curl/dpkg/mvn/gradle/python/pecl/composer/php-ext-* 特化
tests/unit/*.bats        bash 黑盒测试（detect、共享脚本、7 语言 build、php）
tests/unit/test_utils.py Python unittest
_tests/                  e2e：lib.sh + e2e.sh（core/extended profile）+ harness-test.sh（离线自测）+ apps/<lang>/ 示例
.woodpecker/             test-linux.yml 改跑 make test；新增 e2e-linux.yml（PR→smoke，push/tag/cron→extended）
```

## stub 协议（全测试库公共约定）

- 每个 stub 把 `"<name> $*"` 追加到 `$STUB_LOG`；`STUB_<NAME>_BEHAVIOR` 可注入自定义 bash 片段；`STUB_<NAME>_EXIT` 控制退出码
- PATH 注入顺序：`tests/stub` → `rootfs/usr/local/bin`（真脚本）→ 系统（真 jq/yj）
- 特化 stub 提供最小真实语义：install-stack 建层目录+marker；init-stack 导出 `INIT_STACK=1`/`DRYCC_APP`；scanelp 输出可配置 deps；curl/dpkg 支持 fixture 下载/解包

## 已知边界（锁定现状，不修）

- `go/bin/detect:15` 与 `python/bin/detect:15` 的 `tr -d` 字符集误用（`go 1.21`→`1.21` 属巧合）——测试锁定现状
- `generate-launch.sh` args 空格切分会切碎引号内内容——测试锁定 + TODO
- `_scripts/utils.py:28` 的 `eval` 分发——测试锁定 NameError/IndexError 行为

## 依赖说明

- 测试容器：`debian:bookworm-slim`（多架构）+ apt 装 bats/shellcheck/python3/jq；yj 从 GitHub release 下载 v5.1.0（amd64/arm64）
- e2e：podman（socket 转 DOCKER_HOST 供 pack CLI）、pack CLI（缺失时 harness 下载）、可拉取 `registry.drycc.cc/drycc/base:${CODENAME}`（`E2E_BASE_IMAGE` 可覆盖）
