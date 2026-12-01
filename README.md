<p align="center">
  <img src="docs/app-icon.svg" width="140" alt="AI Session Hub logo">
</p>

<h1 align="center">AI Session Hub</h1>

<p align="center">
  <b>macOS 原生的终端 AI 会话管家</b><br>
  <sub>Manage your terminal AI coding agent sessions — monitor, recycle, revive & restore.</sub>
</p>

<p align="center">
  <a href="https://github.com/harrylianghuan/ai-session-hub/releases/latest"><img src="https://img.shields.io/github/v/release/harrylianghuan/ai-session-hub?color=D97757" alt="release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/harrylianghuan/ai-session-hub" alt="license"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2013%2B-lightgrey?logo=apple" alt="platform">
  <img src="https://img.shields.io/badge/arch-universal%20%28arm64%20%2B%20x86_64%29-blue" alt="arch">
  <img src="https://img.shields.io/badge/SwiftUI%20%2B%20Python-零依赖-8E8E93" alt="stack">
</p>

<p align="center">
  <img src="docs/screenshot.svg" width="880" alt="主界面"><br>
  <sub>主界面 · 运行中的会话按 agent 分组(示意图,演示数据)</sub>
</p>

---

## 目录

- [为什么做这个](#为什么做这个)
- [快速开始](#快速开始)
- [功能亮点](#功能亮点)
- [界面导览与交互速查](#界面导览与交互速查)
- [支持的 Agent](#支持的-agent)
- [工作原理](#工作原理)
- [与其他方案的对比](#与其他方案的对比)
- [隐私与安全](#隐私与安全)
- [FAQ](#faq)
- [Roadmap](#roadmap)
- [贡献](#贡献)
- [致谢与声明](#致谢与声明)

## 为什么做这个

用 Claude Code / Codex CLI 干活的人,终端里很快就会散落十几个会话。它们:

- 🍴 **偷偷吃内存**——单个 claude 会话可以吃 100–300MB,十几个就是好几百 MB
- 💔 **重启就乱**——重启终端或电脑后,要手动一个个 `--resume` 找回来
- 🫥 **没人认得出**——哪个会话在干嘛?只有 session ID,没有面孔

AI Session Hub 把这些"野生"会话收编进一个 60MB 的原生小窗口:**看清它、认出它、重启不怕丢**。

## 快速开始

**方式一:直接下载(推荐)**

1. 从 [Releases](https://github.com/harrylianghuan/ai-session-hub/releases/latest) 下载 `AI-Session-Hub-v1.0.0-universal-macos.zip` 并解压
2. 把 **AI Session Hub.app** 拖入「应用程序」文件夹
3. 首次打开:**右键 App → 打开 → 再点「打开」**(个人开发未做 Apple 公证,放行一次即可),或:

```bash
xattr -dr com.apple.quarantine "/Applications/AI Session Hub.app"
```

**方式二:源码构建**

```bash
git clone https://github.com/harrylianghuan/ai-session-hub.git
cd ai-session-hub
./build.sh && open AISessionHub.app
```

> 要求:macOS 13+;Universal 二进制(Apple Silicon / Intel 均可);只需系统自带 Python 3。

## 功能亮点

### 📊 实时资源监控
每 5 秒刷新各会话的 CPU / 内存 / 运行时长。CPU 超 30% 标红、内存超 200MB 标橙——谁在偷偷吃资源一眼可见。顶部汇总卡实时显示合计值。

### 🗂 按 Agent 选项卡分组
顶部一排 agent 芯片(Claude Code / Codex / Gemini …),**点谁显示谁**。带官方品牌标识、会话数角标,装了新 CLI 会自动出现在面板里。

### 💬 会话摘要识别
自动读取每个会话**最近一条对话**作为摘要(🙋 你说的 / 🤖 AI 回的),一眼认出"这是聊数据质量方案的那个会话"。

### ♻️ 闲置会话一键回收
进程活着但超过 24 小时没有新消息 = 闲置。一个按钮批量结束、释放内存;对话历史已落盘,随时能拉回来。列表里每个闲置会话都带「闲置 X 天」徽章。

### 📜 历史会话启动器
不只管活着的——最近 40 个会话(含已结束的)全部列出,带摘要、最后活动时间、目录、状态。**双击任意一条,直接在 iTerm2 复活继续聊**。

### 💾 快照 + 一键恢复
重启前点「保存快照」,重启后点「一键恢复全部」——所有会话在 iTerm2 逐 tab `--resume` 拉回,或恢复进 tmux(现场不中断)。

<p align="center">
  <img src="docs/restore-flow.svg" width="760" alt="恢复流程">
</p>

### 📌 菜单栏常驻 + 水位告警
菜单栏图标实时显示合计资源;AI 会话合计内存超水位(1.5GB)自动变 ⚠️ 提醒你该回收了。

## 界面导览与交互速查

<p align="center">
  <img src="docs/screenshot-history.svg" width="880" alt="历史会话页"><br>
  <sub>历史会话页 · 双击复活任意会话(示意图,演示数据)</sub>
</p>

| 操作 | 效果 |
|---|---|
| 单击会话行 | 选中(可「结束选中」) |
| 双击运行中的行 | 复制该会话 ID(手动 `--resume` 用) |
| 双击历史行 | 在 iTerm2 打开并恢复该会话 |
| 切换顶部芯片 | 只看对应 agent 的会话 |
| 菜单栏图标 | 汇总数据 + 保存快照 / 回收闲置快捷入口 |
| CLI | `python3 ai_sessions.py list / save / restore / history / kill-idle --list` |

## 支持的 Agent

| 级别 | Agent | 能力 |
|---|---|---|
| **深度** | Claude Code、Codex CLI | 会话识别 + 摘要 + 精确 `--resume` 恢复 |
| **标准** | Gemini CLI、OpenCode、Amp、Cursor Agent、Copilot CLI、Qwen Code、Aider、Crush、Goose | 进程识别(含 `node`/`python` 包装形态)+ 资源监控 + 快照恢复(原目录重启) |

新增支持只需在后端 `AGENTS` 注册表加一行。

## 工作原理

**对话历史本来就落盘**:`~/.claude/projects/` 与 `~/.codex/sessions/` 会实时追加每条消息。所以"保存会话"只需记录 `(agent, session_id, 工作目录)` 三元组;恢复 = 在对应目录执行 `claude --resume <id>` / `codex resume <id>`。

会话识别用两个启发式:

1. 进程命令行里的 `--resume <uuid>`(显式恢复过的会话)
2. **进程启动时间 ≈ 会话文件创建时间**对齐(新开的会话)

## 与其他方案的对比

| 方案 | 最适合 | 一句话 |
|---|---|---|
| **tmux** | 事前规划 | 会话跑在 tmux 里根本不会断;但忘了开就享受不到 |
| **AI Session Hub** | 收编存量 | 你已经散落在终端里的十几个会话,现在也能管、能恢复 |
| vibe-kanban / claude-squad 等 | 多 agent 并行编排 | 在自建容器里开新会话,偏重度工作流 |

三者不冲突:新会话放 tmux、存量交给 Hub、重度并行上编排工具。

## 隐私与安全

- **零网络、零遥测**,所有数据留在本机
- 快照只存元数据(路径 / 会话 ID / 摘要前 100 字),存在本机,`.gitignore` 默认排除
- 不读取会话完整内容,不上传任何东西
- 源码两个文件(`ai_sessions.py` + `main.swift`),约 1000 行,可完整审计

## FAQ

**Q:首次打开提示"无法验证开发者"?**
个人开发没有 Apple Developer 账号($99/年)做公证。右键 App → 打开 → 放行一次即可,或用上面的 `xattr` 命令。

**Q:重启后正在执行的任务会续跑吗?**
不会。恢复拉回的是完整对话历史和上下文;执行到一半的命令、终端滚动缓冲、输入框草稿会丢失。

**Q:我的 agent 不在支持列表里?**
标准级已覆盖 11 种常见 CLI。二进制名特殊的话,在后端 `AGENTS` 注册表加一行即可,欢迎提 PR。

**Q:会话数据存在哪?工具会动它吗?**
历史永远在 claude / codex 官方目录里,本工具只**读**元数据和最后一条消息做摘要,不修改、不迁移。

**Q:和 tmux 是竞争关系吗?**
是互补。tmux 让会话不断,Hub 让已经断不了的野生会话也能被管理和恢复;Hub 的「一键恢复」也支持直接恢复进 tmux。

## Roadmap

- [ ] Gemini / OpenCode 等标准级 agent 的会话级精确恢复
- [ ] 全局快捷键快速唤起
- [ ] 会话内容全文搜索
- [ ] 开机自启 + 登录后自动恢复
- [ ] Apple 公证(如果哪天有了开发者账号)

## 贡献

欢迎 Issue / PR:新 agent 适配、UI 打磨、bug 修复。提交前请跑:

```bash
python3 ai_sessions.py list          # 后端功能自检
./build.sh && open AISessionHub.app  # 前端构建验证
```

## 致谢与声明

- Agent 品牌标识来自 [simple-icons](https://simple-icons.org),各商标归其所有者
- 本项目为个人本地工具,与 Anthropic / OpenAI / Google 无关联

## License

[MIT](LICENSE) © harrylianghuan
