# Orca 本地安全加固与源码魔改指南

本 Fork 基于上游 `stablyai/orca` 维护，默认在源代码中硬关闭所有匿名遥测与中心上报通道，并提供安全的上游同步、前置审计与一键打包安装脚本。

## 分支结构

- `main`：纯净的上游 `upstream/main` 镜像分支，**不要在此分支直接提交自定义改动**。
- `custom/hardened`：长期维护基线分支，包含：
  1. 零遥测与零中心上报加固补丁（16 个文件）；
  2. `local-hardened/` 本地同步、审计、编译与安装脚本。
- `custom/<feature>`（按需创建）：建议从 `custom/hardened` 拉出功能分支进行源码魔改，验证稳定后再合并回 `custom/hardened`。

## 1. 同步上游更新 + 安全 Diff 审计

一键同步 `upstream/main`，输出安全审查摘要（依赖清单变动、原生代码改动、新增外连 URL / 遥测关键词），并把 `custom/hardened` 变基到最新代码：

```bash
# 变基到最新 upstream/main
./local-hardened/sync-upstream.sh

# 或变基到指定发布 tag（推荐追求稳定性时使用）
./local-hardened/sync-upstream.sh v1.4.280
```

确认无异常后推到自己的 Fork：

```bash
git push --force-with-lease origin custom/hardened
```

## 2. 基于源码进行魔改

```bash
# 在 custom/hardened 上创建特性分支或直接提交
git checkout -b custom/my-mod custom/hardened
# ...修改代码并提交...
git commit -am "feat: my custom modification"
```

> **注意**：公开 Fork 仓库的提交全网可见，**切勿提交个人路径、API Key、Token 或隐私配置**。

## 3. 编译、无额外权限签名、备份并安装

仅编译验证（不覆盖 `/Applications/Orca.app`）：

```bash
./local-hardened/build-and-install.sh
```

完整编译并自动备份旧 App 与对话数据后替换安装并启动：

```bash
./local-hardened/build-and-install.sh --install
```

若系统默认 `node` 不是 `24.x`，可通过 `ORCA_NODE24_BIN` 指定 Node 24 + pnpm 所在目录；已安装好 `node_modules` 时可追加 `--skip-install-deps` 跳过依赖安装。

## 4. 已内置加固关闭的 16 处主进程模块

- `src/main/telemetry/{client,consent,opt-out-capture,posthog-transport}.ts`：编译期关闭 `TELEMETRY_ENABLED` 并消除 PostHog 传输，强制 `orca_disabled` 且阻止退出事件上报。
- `src/main/observability/diagnostic-upload-endpoint.ts`：禁止诊断包上传端点解析。
- `src/main/orca-profiles/cloud-auth/desktop-client-report.ts`：禁止附带 `x-orca-client` 等桌面端信息头。
- `src/main/ipc/feedback/feedback-request.ts`：禁止向 `orca.dev/v1/feedback` 提交反馈。
- `src/main/updater/{lifecycle/updater-setup,lifecycle/updater-scheduling,lifecycle/updater-menu-checks,nudges/nudge-campaign,releases/updater-changelog}.ts`：禁用自动更新检查、升级引导弹窗和更新日志拉取。
- `src/main/remote-policies/release-asset-policy-live-update.ts`：禁用 GitHub Release 远程策略轮询（含紧急最低版本策略与 WSL 策略）。
- `src/main/agent-cli-update/agent-cli-model-requirements.ts`：固定使用本地内置模型清单，禁止每小时拉取 GitHub raw 文件。
- `src/main/plugins/catalog/{plugin-install-stats-service,plugin-kill-list-service}.ts`：禁止每 6 小时拉取插件安装统计与吊销列表。
- `src/shared/bots/{bot-look-around,bot-tidy-up}.ts`：默认关闭 Bot「巡视（Look around）」与夜间「记忆维护（Tidy-up）」（`on: false`），避免后台自动起 Agent 会话，仅在手动开启时运行。
- `src/shared/settings/{default-global-settings,host-owned-settings}.ts` 与 `src/main/runtime/agent-session/installation/runtime-structured-agent-session-bootstrap.ts`：默认关闭 Claude 长会话闲时自动压缩（`nativeChatIdleCompaction: false`），避免弃用长会话在闲置约 54 分钟时后台自动触发 `/compact`；仍可在设置页 `Chat → Compact idle Claude chats` 手动开启。
