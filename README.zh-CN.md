<p align="center">
  <img src="docs/app-icon.svg" width="140" alt="AI Session Hub logo">
</p>

<h1 align="center">AI Session Hub</h1>

<p align="center">
  <b>macOS 原生的终端 AI 会话管家</b><br>
  <sub>管理你的 Claude Code / Codex / Gemini 会话:监控 · 回收 · 复活 · 恢复</sub>
</p>

<p align="center">
  English · <a href="README.md">简体中文</a>
</p>

<p align="center">
  <a href="https://github.com/harrylianghuan/ai-session-hub/releases/latest"><img src="https://img.shields.io/github/v/release/harrylianghuan/ai-session-hub?color=D97757" alt="release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/harrylianghuan/ai-session-hub" alt="license"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2013%2B-lightgrey?logo=apple" alt="platform">
  <img src="https://img.shields.io/badge/arch-universal%20%28arm64%20%2B%20x86_64%29-blue" alt="arch">
  <img src="https://img.shields.io/badge/SwiftUI%20%2B%20Python-零依赖-8E8E93" alt="stack">
</p>

<p align="center">
  <img src="docs/screenshot-main.png" width="880" alt="主界面"><br>
  <sub>主界面 · 会话按 agent 分组(演示模式实拍)</sub>
</p>

---

## 为什么做这个

用 Claude Code / Codex CLI 干活的人,终端里很快就会散落十几个会话。它们:

- 🍴 **偷偷吃内存**——单个 claude 会话可以吃 100–300MB
- 💔 **重启就乱**——重启终端或电脑后,要手动一个个 `--resume` 找回来
- 🫥 **没人认得出**——只有 session UUID,不知道哪个会话在聊什么

AI Session Hub 把这些"野生"会话收编进一个 ~28MB 的原生小窗口:**看清它、认出它、重启不怕丢**。

## 功能

### 📊 实时资源监控
每 5 秒刷新各会话 CPU / 内存 / 运行时长。CPU 超 30% 标红、内存超 200MB 标橙,顶部汇总卡实时显示合计。

### 🗂 按 Agent 选项卡分组
一排 agent 芯片(Claude Code / Codex / Gemini…),带官方品牌标识和会话数角标——点谁显示谁。新装的 CLI 自动出现。

### 💬 会话摘要
自动读取每个会话**最近一条对话**做摘要(🙋 你说的 / 🤖 AI 回的),一眼认出"这是聊数据质量方案的那个会话"。

### ♻️ 闲置会话回收
超过 24 小时没有新消息的会话标记为闲置(带「闲置 X 天」徽章),一个按钮批量结束、释放内存;历史已落盘,随时可复活。

### 📜 历史会话启动器
最近 40 个会话(含已结束的)全部列出,带摘要、最后活动时间、目录、状态。**双击任意一条,在 iTerm2 复活继续聊**。

<p align="center">
  <img src="docs/screenshot-history-real.png" width="880" alt="历史会话"><br>
  <sub>历史会话启动器 —— 双击任意一条即可复活</sub>
</p>

### 🔍 全文搜索
搜索**全部会话的完整对话内容**(不只摘要),命中片段中**关键词橙色高亮**。默认最近 14 天,`--all` 可全量。实测 1.2GB 数据:新词 0.28s、重复词 0.035s。

<p align="center">
  <img src="docs/screenshot-search.png" width="880" alt="全文搜索"><br>
  <sub>搜索 "retry" —— 每个命中会话的关键词都高亮标出</sub>
</p>

### 💾 快照 + 一键恢复
重启前保存 `(agent, 会话ID, 工作目录)` 快照;重启后一键恢复——恢复到 iTerm2(逐 tab `--resume`)或 tmux(现场不中断)。**每 10 分钟自动快照**,不怕忘点。

<p align="center">
  <img src="docs/restore-flow.svg" width="760" alt="恢复流程">
</p>

### 🗑 回收站与重命名
结束的会话可移入内置回收站,支持恢复/清空;常用会话可重命名,快速识别。

<p align="center">
  <img src="docs/screenshot-trash.png" width="880" alt="回收站"><br>
  <sub>回收站 —— 可恢复或清空已归档的会话</sub>
</p>

### 📌 菜单栏常驻
模板风格菜单栏图标(自动适配深浅色),实时汇总 + 快捷操作;AI 会话合计内存超水位自动变 ⚠️。

## 性能

在 1.2GB 真实会话数据上实测:

| 操作 | 耗时 |
|---|---|
| 5s 常规刷新 | 0.33s(数据无变化时前端零渲染) |
| 搜索 · 重复关键词 | 0.035s |
| 搜索 · 新关键词 | 0.28s |
| 常驻内存 | ~28MB |
| 后台 CPU | ≈ 0% |

零索引、零常驻服务、零网络——grep + 缓存搞定一切。

## 安装

### 方式一:直接下载(推荐)

1. 从 [Releases](https://github.com/harrylianghuan/ai-session-hub/releases/latest) 下载 `AI-Session-Hub-v1.1.0-universal-macos.zip` 并解压
2. 把 **AI Session Hub.app** 拖入「应用程序」文件夹
3. 首次打开:**右键 App → 打开 → 再点「打开」**(个人开发未做 Apple 公证,放行一次即可),或:

```bash
xattr -dr com.apple.quarantine "/Applications/AI Session Hub.app"
```

要求:macOS 13+;Universal 二进制(Apple Silicon / Intel);只需系统自带 Python 3。

### 方式二:源码构建

```bash
git clone https://github.com/harrylianghuan/ai-session-hub.git
cd ai-session-hub
./build.sh && open AISessionHub.app
```

## 支持的 Agent

| 级别 | Agent | 能力 |
|---|---|---|
| **深度** | Claude Code、Codex CLI | 会话识别 + 摘要 + 精确 `--resume` 恢复 |
| **标准** | Gemini CLI、OpenCode、Amp、Cursor Agent、Copilot CLI、Qwen Code、Aider、Crush、Goose | 进程识别(含 `node`/`python` 包装形态)+ 资源监控 + 快照恢复(原目录重启) |

新增支持只需在后端 `AGENTS` 注册表加一行。

## 工作原理

**对话历史本来就落盘**:`~/.claude/projects/` 与 `~/.codex/sessions/` 会实时追加每条消息。所以"保存会话"只需记录三元组;恢复 = 在对应目录执行 `claude --resume <id>` / `codex resume <id>`。

会话识别用两个启发式:进程 argv 里的 `--resume <uuid>`,以及**进程启动时间 ≈ 会话文件创建时间**对齐。

## 与其他方案的对比

| 方案 | 最适合 | 一句话 |
|---|---|---|
| **tmux** | 事前规划 | 会话跑在 tmux 里根本不会断;忘了开就享受不到 |
| **AI Session Hub** | 收编存量 | 你已经散落在终端里的十几个会话,现在也能管、能恢复 |
| vibe-kanban / claude-squad 等 | 多 agent 并行编排 | 在自建容器里开新会话,偏重度工作流 |

三者互补:新会话放 tmux、存量交给 Hub、重度并行上编排工具。

## 隐私与安全

- **零网络、零遥测**,所有数据留在本机
- 快照只存元数据(路径 / 会话 ID / 摘要前 100 字),`.gitignore` 默认排除
- 约 1000 行可完整审计的源码(`ai_sessions.py` + `main.swift`)

## FAQ

**Q:首次打开提示"无法验证开发者"?**
个人开发没有 Apple Developer 账号($99/年)做公证。右键 App → 打开,放行一次即可。

**Q:重启后正在执行的任务会续跑吗?**
不会。恢复拉回的是完整对话上下文;执行到一半的命令、终端滚动缓冲、输入框草稿会丢失。

**Q:我的 agent 不在支持列表里?**
标准级已覆盖 11 种常见 CLI。二进制名特殊的话,在后端 `AGENTS` 注册表加一行即可,欢迎提 PR。

**Q:会话数据存在哪?工具会动它吗?**
历史永远在 claude / codex 官方目录里,本工具只**读**元数据和最后一条消息做摘要,不修改、不迁移。

**Q:和 tmux 是竞争关系吗?**
是互补。tmux 让会话不断,Hub 让已经断不了的野生会话也能被管理和恢复;Hub 的「一键恢复」也支持直接恢复进 tmux。

## Roadmap

- [ ] 标准级 agent 的会话级精确恢复(Gemini session 匹配)
- [ ] 全局快捷键快速唤起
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
