# Pomo

[中文](#中文) | [English](#english)

## 中文

### 简介

CLI · macOS · iPhone 的番茄钟 / 心流计时器，带追加式事件同步。

- **CLI**：独立 Python 包，PyPI 名称 `pomo-timer`，命令 `pomo`。
- **macOS**：SwiftUI 应用，含菜单栏状态项；共享核心代码位于 `mac/PomoKit/`。
- **iPhone / iPad**：SwiftUI 应用，含 Live Activity / `PomoWidgets` 扩展；与 macOS 共用同一套 `mac/PomoKit/` 核心。

### 截图

#### macOS

<table>
  <tr>
    <td align="center" valign="top"><img src="assets/screenshots/mac-timer.png" width="230" alt="Pomo for macOS — Timer"><br><sub><b>计时</b></sub></td>
    <td align="center" valign="top"><img src="assets/screenshots/mac-statistics.png" width="480" alt="Pomo for macOS — Insights: Statistics"><br><sub><b>统计</b></sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="assets/screenshots/mac-settings.png" width="300" alt="Pomo for macOS — Settings"><br><sub><b>设置</b></sub></td>
    <td align="center" valign="top"><img src="assets/screenshots/mac-lookup.png" width="480" alt="Pomo for macOS — Insights: Lookup"><br><sub><b>查询</b></sub></td>
  </tr>
</table>

#### iPhone

<table>
  <tr>
    <td align="center" valign="top"><img src="assets/screenshots/ios-timer.png" width="185" alt="Pomo for iPhone — Timer"><br><sub><b>计时</b></sub></td>
    <td align="center" valign="top"><img src="assets/screenshots/ios-statistics.png" width="185" alt="Pomo for iPhone — Statistics"><br><sub><b>统计</b></sub></td>
    <td align="center" valign="top"><img src="assets/screenshots/ios-lookup.png" width="185" alt="Pomo for iPhone — Lookup"><br><sub><b>查询</b></sub></td>
    <td align="center" valign="top"><img src="assets/screenshots/ios-settings.png" width="185" alt="Pomo for iPhone — Settings"><br><sub><b>设置</b></sub></td>
  </tr>
</table>

### 一键部署（macOS + iPhone）

仓库不再发布预编译的 macOS / iPhone 安装包：免费或开发签名的 iPhone App 会在 7 天后过期（付费开发者账号为 1 年），预编译版本很快会失效。改用仓库内的一键部署脚本，每次重新构建并自动续签，数据不会丢失。

前提：macOS 14+、已安装 Xcode、Xcode 已登录 Apple ID；iPhone 已连接、解锁并信任此 Mac。安装 `fzf` 时提供交互式设备选择，没有 `fzf` 时自动退化为编号选择。

```sh
chmod +x scripts/deploy.sh
./scripts/deploy.sh
```

脚本会：

1. 运行 `xcrun xctrace list devices` 获取物理设备列表，用 `fzf` 选择要部署的 iPhone（列表中 UDID 自动打码；也可用 `IPHONE_UDID=...` 跳过选择）。
2. 自动从本机签名证书识别 `DEVELOPMENT_TEAM`（也可用 `TEAM_ID=...` 指定）；脚本不保存任何设备 UDID、Team ID 或个人路径。
3. Release 构建 macOS 版并安装到 `/Applications/Pomo.app`（无写权限时使用 `~/Applications/Pomo.app`），随后启动。
4. Release 构建并安装 iPhone 版（使用临时空 entitlements，兼容免费个人团队；iCloud Drive 文件夹同步不受影响），并尝试启动。
5. 脚本退出时自动清理临时文件。

**过期后重新运行 `./scripts/deploy.sh` 即可续签并保留所有本地数据。** 如果启动时提示设备锁屏，解锁 iPhone 后运行脚本末尾打印的 `xcrun devicectl ... launch` 命令，或重新执行脚本即可。

<p align="center">
  <img src="assets/screenshots/deploy-select-device.png" width="720" alt="部署脚本设备选择，UDID 已打码"><br>
  <sub>设备选择（示意图：UDID 已打码）</sub>
</p>

<p align="center">
  <img src="assets/screenshots/deploy-complete.png" width="720" alt="部署脚本完成输出"><br>
  <sub>部署完成（示意图）</sub>
</p>

### 功能

- **计时**：番茄钟 / 心流、圆环表盘、时长预设与 ±5 分钟步进、拖动表盘调整时间、标签（Tag）与备注（Mark）选择、状态（工作日 / 假期 / 休假）、系统通知、Live Activity / 动态岛。
- **统计**：按标签或备注分组、按状态分组、周末拆分、时间窗口筛选、占比条、按需查询（进入页面时查询可开关）。
- **查询**：按标签 / 备注 / 时间筛选会话、按天分组、多选删除、已折算 / 待折算图标标记。
- **设置**：状态、外观（跟随系统 / 浅色 / 深色）、界面尺寸、语言（English / 中文）、iCloud Drive 同步文件夹、赞助与版本信息。
- **同步**：Mac 与 iPhone 之间通过 iCloud Drive 文件夹同步追加式事件日志：单写者设备目录、HLC 混合逻辑时钟、原子不可变分段、墓碑、版本化快照、纯函数确定性合并。
- **字体与本地化**：中文使用文楷字体（LXGW WenKai），英文保持系统字体与圆角数字；全量双语界面。

### 数据模型与同步

所有客户端共享同一套 SQLite 表：`pomos`、`days`、`tags`、`marks`、`states`、`settings`、`runtime`；Mac / iOS 本地库额外包含 `applied_events` 与 `sync_state`。

- **各自本地库**：Mac 与 iPhone 各自维护本地 SQLite，不再共享或同步 `pomo.db`。Mac 默认位于 `~/Library/Application Support/pomo/pomo.db`，iPhone 位于 App 沙盒；可用 `POMO_DB` 覆盖路径（Mac / CLI）。
- **单写者同步目录**：在两端选择同一个 iCloud Drive /“文件”文件夹后，只在该文件夹下写入 `.pomo-sync/devices/<设备ID>/events/<yyyy-MM-dd>/seg-NNNNNN.ndjson`、`.pomo-sync/devices/<设备ID>/snapshots/snapshot_v1_NNNNNN.json` 与设备信息 `.pomo-sync/devices/<设备ID>/device.json`（记录设备名称、平台、型号、系统版本和 App 版本，仅本设备写入，不参与合并）。每台设备只写自己的设备目录，绝不修改其他设备的文件；旧的可见 `pomo-sync/` 目录仅作升级兼容读取。
- **事件**：本地数据变更会追加不可变事件：`session_recorded`、`session_deleted`、`catalog_added`、`catalog_deleted`、`state_changed`、`initial_state_set`。运行中的计时器与待选 tag/mark 只保存在本地 `runtime`，不跨端同步；只有计时结束或手动停止时才产生 `session_recorded`（包含完整起止时间、分钟数、tag、mark、flow、目标时长）。
- **排序与幂等**：每个事件有全局唯一 `eventID` 和 HLC（毫秒 + 逻辑计数器）；合并顺序固定为 `(HLC, deviceID, eventID)`，与 iCloud 到达顺序无关。`applied_events` 记录已处理事件 ID，重复事件直接跳过。
- **分段与原子写入**：事件按本地日期分目录，每段最多 500 条；先写隐藏 `.tmp`，回读校验后原子 rename 为 `.ndjson`，已有分段与版本化快照永不修改或覆盖。
- **墓碑与纯函数重算**：删除会话会留下 `session_deleted` 墓碑，永远压制对应创建记录；`pomos`、`states`、`tags`、`marks`、`days` 都可根据事件集合通过纯函数 reducer 确定性重建。
- **快照**：每累计 500 条事件生成一个带版本号的快照（`snapshot_v1_NNNNNN.json`），不覆盖旧快照；新设备加载快照 + 后续日志即可恢复。
- **旧数据迁移**：已有本地库或旧共享 `pomo.db` 会转换成确定性的 `legacy:*` 基线事件导入，多设备导入同一旧库可幂等去重。
- **CLI 同步**：Python CLI 在共享 Mac 本地库时也会向 `applied_events` 追加同格式事件，因此 CLI 的记录、删除、状态切换和 tag/mark 目录修改会通过 Mac 设备日志同步，并在事件重算时保留。
- **同步触发**：本地事件约 150ms 后导出；启动、回到前台、每 10 秒及数据变更后会拉取远端日志并合并。
- **冲突策略**：不再产生共享 `pomo.db` 文件级冲突。多设备并发修改时，各端按 `(HLC, deviceID, eventID)` 排序后执行同一纯函数 reducer，最终状态一致。

### 状态与预设标签 / 备注

- 状态只有 `workday`（工作日）、`holiday`（假期）、`vacation`（休假），旧 `weekend` 自动迁移为 `workday`。`settings.split_weekends` 开启时（默认），统计会在日历周末自动拆分出 `weekend`。
- 首次开始计时前会要求选择初始状态（默认 `vacation`）。若自上次切换后没有新会话且无运行中会话，切换状态会复用上一行 `since`。
- 空闲时可在 App 的标签 / 备注胶囊或 CLI 的 `pomo tag` / `pomo mark` 预设下一次会话的值（存在 `runtime.pending_tag` / `pending_mark`，仅本地）；开始计时时消费并清空。

### CLI

CLI 是独立的 Python 包，PyPI 名称为 `pomo-timer`，命令为 `pomo`：

```sh
pipx install pomo-timer
pomo start --duration 25 --tag work --mark deep
pomo status
pomo days --state
pomo list --tag work
pomo delete --tag work
```

- 当前最新版本：`0.3.0`（<https://pypi.org/project/pomo-timer/0.3.0/>）
- CLI 支持 `POMO_DB` 环境变量；在 macOS 上默认与 Mac App 共用同一个本地库，并写入同样的事件日志。
- 完整 CLI 文档见 [`cli/README.md`](cli/README.md)。

### 开发

```sh
# CLI 测试
cd cli && python3 -m unittest discover -s tests -v

# 重新生成 Xcode 工程（需要 ruby + xcodeproj gem）
ruby scripts/generate_projects.rb

# macOS 本地构建（需替换为你的 Team ID；部署推荐直接用 scripts/deploy.sh）
cd mac
xcodebuild -project Pomo.xcodeproj -scheme PomoMac -configuration Release \
  DEVELOPMENT_TEAM=<TEAM_ID> CODE_SIGN_STYLE=Automatic build

# iPhone 构建
cd iphone
xcodebuild -project Pomo.xcodeproj -scheme Pomo -configuration Release \
  -destination 'id=<UDID>' DEVELOPMENT_TEAM=<TEAM_ID> CODE_SIGN_STYLE=Automatic build
```

目录结构：

```text
cli/                         Python CLI（PyPI: pomo-timer）
mac/PomoKit/                 共享 SwiftUI 核心：SQLite、同步引擎、ViewModel、视图与字体
mac/PomoKit/Fonts/           内置中文字体 LXGW WenKai
mac/PomoMac/                 macOS App 入口与 Info.plist
iphone/                      iPhone / iPad App、PomoWidgets Live Activity 扩展与资源
scripts/deploy.sh            一键构建并部署 macOS + iPhone
scripts/generate_projects.rb Xcode 工程生成脚本
assets/screenshots/          README 截图
```

### 发布与 PyPI

- **App 发布**：GitHub 上不再提供预编译 App Release（开发签名会过期），统一使用 [`scripts/deploy.sh`](scripts/deploy.sh) 本地构建部署。
- **CLI 发布**：PyPI 项目为 `pomo-timer`，代码仓库为 <https://github.com/qqiwei/pomo>。`.github/workflows/publish.yml` 使用 GitHub OIDC Trusted Publishing（无需 token secret），触发方式为手动 `workflow_dispatch` 或推送 `cli-pypi-v*` tag，避免创建 GitHub App Release 时误触发。
- PyPI 项目 URL 来自最新上传版本的元数据，修改 `cli/pyproject.toml` 的 `[project.urls]` 并提升版本后发布新版本即可刷新：

```sh
cd cli
python3 -m pip install build twine
python3 -m build
python3 -m twine check dist/*
# 配置好 PyPI Trusted Publishing 后：
gh workflow run publish.yml -R qqiwei/pomo
```

PyPI Trusted Publisher 设置（项目 `pomo-timer` → Publishing）：Owner `qqiwei`、Repository `pomo`、Workflow `publish.yml`、Environment `pypi`。

### 安全与隐私

- 无遥测、无账号、无第三方统计 SDK；所有数据保存在本地 SQLite 或你选择的 iCloud Drive 文件夹中。
- 同步日志为只追加纯文本，每台设备只写自己的目录；事件不含密码、token 或个人账号信息。
- `scripts/deploy.sh` 不硬编码 UDID、Team ID、Apple ID 或个人目录；设备选择界面会对 UDID 打码；临时 entitlements 与构建目录在退出时自动清理。
- PyPI 发布使用 OIDC Trusted Publishing，不在仓库或 GitHub Secrets 中保存 PyPI token。
- 仓库内的截图使用演示数据，且不包含真实设备 UDID 或个人账号信息。

### 许可

MIT — 见 [`cli/LICENSE`](cli/LICENSE)。

---

## English

### Overview

Pomodoro / flowtime timer for CLI, macOS and iPhone with append-only event sync.

- **CLI**: standalone Python package `pomo-timer`, command `pomo`.
- **macOS**: SwiftUI app with a menu-bar status item; shared core lives in `mac/PomoKit/`.
- **iPhone / iPad**: SwiftUI app with Live Activity / `PomoWidgets` extension, compiling the same `mac/PomoKit/` core.

### Screenshots

#### macOS

<table>
  <tr>
    <td align="center" valign="top"><img src="assets/screenshots/en/mac-timer.png" width="230" alt="Pomo for macOS — Timer"><br><sub><b>Timer</b></sub></td>
    <td align="center" valign="top"><img src="assets/screenshots/en/mac-statistics.png" width="480" alt="Pomo for macOS — Insights: Statistics"><br><sub><b>Insights — Statistics</b></sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="assets/screenshots/en/mac-settings.png" width="300" alt="Pomo for macOS — Settings"><br><sub><b>Settings</b></sub></td>
    <td align="center" valign="top"><img src="assets/screenshots/en/mac-lookup.png" width="480" alt="Pomo for macOS — Insights: Lookup"><br><sub><b>Insights — Lookup</b></sub></td>
  </tr>
</table>

#### iPhone

<table>
  <tr>
    <td align="center" valign="top"><img src="assets/screenshots/en/ios-timer.png" width="185" alt="Pomo for iPhone — Timer"><br><sub><b>Timer</b></sub></td>
    <td align="center" valign="top"><img src="assets/screenshots/en/ios-statistics.png" width="185" alt="Pomo for iPhone — Statistics"><br><sub><b>Statistics</b></sub></td>
    <td align="center" valign="top"><img src="assets/screenshots/en/ios-lookup.png" width="185" alt="Pomo for iPhone — Lookup"><br><sub><b>Lookup</b></sub></td>
    <td align="center" valign="top"><img src="assets/screenshots/en/ios-settings.png" width="185" alt="Pomo for iPhone — Settings"><br><sub><b>Settings</b></sub></td>
  </tr>
</table>

### One-click deploy (macOS + iPhone)

Prebuilt macOS / iPhone binaries are no longer attached to GitHub Releases: development-signed iPhone apps expire after 7 days with a free Apple ID (1 year with a paid team). Use the one-click script in this repo to rebuild and renew the signature at any time. Your data is preserved.

Requirements: macOS 14+, Xcode signed in with your Apple ID, and an iPhone that is connected, unlocked and trusted by this Mac. When `fzf` is installed the script shows an interactive device picker; otherwise it falls back to a numbered menu.

```sh
chmod +x scripts/deploy.sh
./scripts/deploy.sh
```

What the script does:

1. Reads physical devices from `xcrun xctrace list devices` and lets you pick one with `fzf` (UDIDs are masked in the picker; `IPHONE_UDID=...` skips the picker).
2. Detects the signing team from your local certificate (or honours `TEAM_ID=...`). No device UDID, team ID, personal path or account name is stored in the repo.
3. Builds Pomo for macOS in Release and installs it to `/Applications/Pomo.app` (or `~/Applications/Pomo.app` when `/Applications` is not writable), then launches it.
4. Builds Pomo for iPhone in Release with temporary empty entitlements (compatible with free personal teams; iCloud Drive folder sync still works), installs it and tries to launch it.
5. Cleans temporary files on exit.

Re-run `./scripts/deploy.sh` whenever the iPhone signature expires; local data is kept. If launching reports a locked device, unlock the iPhone and run the printed `xcrun devicectl ... launch` command or re-run the script.

<p align="center">
  <img src="assets/screenshots/deploy-select-device.png" width="720" alt="Deploy script device picker with masked UDIDs"><br>
  <sub>Device picker (illustrative; UDIDs masked)</sub>
</p>

<p align="center">
  <img src="assets/screenshots/deploy-complete.png" width="720" alt="Deploy script completed successfully"><br>
  <sub>Successful deploy output (illustrative)</sub>
</p>

### Features

- **Timer**: pomodoro / flowtime sessions, dial ring, presets and ±5 minute steppers, drag-to-adjust duration, tag & mark pickers, workday / holiday / vacation state, notifications, Live Activity / Dynamic Island.
- **Insights**: statistics grouped by tag or mark, state breakdown with optional weekend split, time-range filters, query-on-enter toggle, and searchable session lookup with multi-select deletion.
- **Settings**: state, appearance (system / light / dark), interface size, language (English / 中文), iCloud Drive sync folder, sponsor and version info.
- **Sync**: append-only HLC-ordered event logs through a shared iCloud Drive folder with single-writer device folders, atomic immutable segments, tombstones, versioned snapshots and deterministic pure-fold merge.
- **Typography & localisation**: WenKai (LXGW WenKai) Chinese typography, system rounded numerals for English, full bilingual UI.

### Data model and sync

All clients share the same SQLite schema (`pomos`, `days`, `tags`, `marks`, `states`, `settings`, `runtime`); Mac / iOS add `applied_events` and `sync_state` locally.

- **Local database per device**: Mac and iPhone each keep their own SQLite database; `pomo.db` is never shared or synced. Mac defaults to `~/Library/Application Support/pomo/pomo.db`; iPhone uses its app sandbox. `POMO_DB` overrides the path (Mac / CLI).
- **Single-writer sync folder**: choose the same iCloud Drive / Files folder on both devices. The app writes only `.pomo-sync/devices/<deviceID>/events/<yyyy-MM-dd>/seg-NNNNNN.ndjson`, `.pomo-sync/devices/<deviceID>/snapshots/snapshot_v1_NNNNNN.json` and device metadata `.pomo-sync/devices/<deviceID>/device.json` (name, platform, model, OS and app version; written only by the owning device and never used for merging) inside its own device folder, and never modifies other devices' files. The old visible `pomo-sync/` root is read only for upgrades.
- **Events**: mutations append immutable events (`session_recorded`, `session_deleted`, `catalog_added`, `catalog_deleted`, `state_changed`, `initial_state_set`). Running timers and pending tag/mark values stay in local `runtime` only; `session_recorded` is emitted only when a session ends or is manually stopped (with complete start/end time, minutes, tag, mark, flow and target duration).
- **Ordering & idempotency**: every event has a globally unique `eventID` and an HLC (wall milliseconds + logical counter). Merge order is `(HLC, deviceID, eventID)`, independent of iCloud arrival order. `applied_events` records processed event IDs so duplicates are skipped.
- **Segments & atomic writes**: events are grouped by local day into segments of at most 500 events, written to a hidden `.tmp` file, read-back verified, then atomically renamed to `.ndjson`. Existing segments and versioned snapshots are never modified or overwritten.
- **Tombstones & pure recomputation**: deleting a session leaves a `session_deleted` tombstone that permanently suppresses its creation record. `pomos`, `states`, `tags`, `marks` and `days` are rebuilt deterministically from the event set with a pure reducer.
- **Snapshots**: a versioned snapshot (`snapshot_v1_NNNNNN.json`) is written every 500 events without overwriting older snapshots; a new device restores state from a snapshot plus subsequent logs.
- **Legacy migration**: existing local or old shared `pomo.db` data is converted into deterministic `legacy:*` baseline events, deduplicating idempotently across devices.
- **CLI sync**: the Python CLI appends the same event format to `applied_events` when sharing the Mac local DB, so CLI sessions, deletions, state switches and tag/mark catalogue changes sync through the Mac device log and survive replay.
- **Triggers**: local events flush after ~150 ms; remote logs are pulled on launch, foreground activation, every 10 seconds and after mutations.
- **Conflict policy**: there are no shared `pomo.db` file conflicts. Concurrent edits from multiple devices are sorted by `(HLC, deviceID, eventID)` and folded with the same pure reducer, converging to identical state.

### States & preset tag / mark

- States are `workday`, `holiday`, `vacation`; legacy `weekend` is normalised to `workday`. Weekend breakdown is derived from the calendar when `settings.split_weekends` is enabled (default).
- The first start prompts for an initial state (default `vacation`). Switching state without new sessions or a running session since the previous switch reuses the last `since` row.
- While idle, the tag/mark pills in the app or `pomo tag` / `pomo mark` in the CLI preset the next session (stored in local `runtime.pending_tag` / `pending_mark`); starting consumes and clears them.

### CLI

`pomo-timer` is published on PyPI (`pomo` command):

```sh
pipx install pomo-timer
pomo start --duration 25 --tag work --mark deep
pomo status
pomo days --state
pomo list --tag work
pomo delete --tag work
```

- Latest version: `0.3.0` (<https://pypi.org/project/pomo-timer/0.3.0/>)
- Supports `POMO_DB`; on macOS it defaults to the same local database as the Mac app and writes the same event log.
- Full CLI reference: [`cli/README.md`](cli/README.md).

### Development

```sh
# CLI tests
cd cli && python3 -m unittest discover -s tests -v

# Regenerate Xcode projects (requires ruby + xcodeproj gem)
ruby scripts/generate_projects.rb

# macOS local build (replace with your Team ID; prefer scripts/deploy.sh)
cd mac
xcodebuild -project Pomo.xcodeproj -scheme PomoMac -configuration Release \
  DEVELOPMENT_TEAM=<TEAM_ID> CODE_SIGN_STYLE=Automatic build

# iPhone build
cd iphone
xcodebuild -project Pomo.xcodeproj -scheme Pomo -configuration Release \
  -destination 'id=<UDID>' DEVELOPMENT_TEAM=<TEAM_ID> CODE_SIGN_STYLE=Automatic build
```

Layout:

```text
cli/                         Python CLI (PyPI: pomo-timer)
mac/PomoKit/                 shared SwiftUI core: SQLite, sync engine, view model, views, fonts
mac/PomoKit/Fonts/           bundled LXGW WenKai font
mac/PomoMac/                 macOS app entry and Info.plist
iphone/                      iPhone / iPad app, PomoWidgets Live Activity extension, assets
scripts/deploy.sh            one-click macOS + iPhone build & deploy
scripts/generate_projects.rb Xcode project generator
assets/screenshots/          README screenshots
```

### Releasing & PyPI

- **App releases**: prebuilt app binaries are no longer published on GitHub Releases because development signatures expire; use [`scripts/deploy.sh`](scripts/deploy.sh) locally.
- **CLI releases**: PyPI project `pomo-timer`, repository <https://github.com/qqiwei/pomo>. `.github/workflows/publish.yml` uses GitHub OIDC Trusted Publishing (no token secret) and runs on manual `workflow_dispatch` or `cli-pypi-v*` tags, so creating an app GitHub release does not trigger it accidentally.
- PyPI project URLs come from the metadata of the newest uploaded distribution. Update `[project.urls]` in `cli/pyproject.toml`, bump the version and publish a new release:

```sh
cd cli
python3 -m pip install build twine
python3 -m build
python3 -m twine check dist/*
# after configuring PyPI Trusted Publishing:
gh workflow run publish.yml -R qqiwei/pomo
```

PyPI Trusted Publisher settings (project `pomo-timer` → Publishing): Owner `qqiwei`, Repository `pomo`, Workflow `publish.yml`, Environment `pypi`.

### Security & privacy

- No telemetry, accounts or third-party analytics. Data stays in the local SQLite database or your chosen iCloud Drive folder.
- Sync logs are append-only plain text; each device writes only its own folder, and events contain no passwords, tokens or account details.
- `scripts/deploy.sh` stores no UDID, team ID, Apple ID or personal path; the device picker masks UDIDs and temporary entitlements/build folders are cleaned on exit.
- PyPI publishing uses OIDC trusted publishing without token secrets in the repo or GitHub Secrets.
- README screenshots use demo data and contain no real device identifiers or personal account information.

### License

MIT — see [`cli/LICENSE`](cli/LICENSE).
