<p align="center">
  <img src="docs/app-icon.svg" width="140" alt="AI Session Hub logo">
</p>

<h1 align="center">AI Session Hub</h1>

<p align="center">
  <b>macOS 原生的终端 AI 会话管家</b><br>
  管理散落在终端里的 Claude Code / Codex / Gemini 会话:实时资源监控 · 闲置回收 · 历史复活 · 快照一键恢复
</p>

<p align="center">
  <img src="docs/screenshot.svg" width="880" alt="AI Session Hub 界面示意">
</p>

<p align="center"><sub>界面示意图(演示数据)</sub></p>

## 安装

### 方式一:直接下载(推荐)

1. 从 [Releases](https://github.com/harrylianghuan/ai-session-hub/releases/latest) 下载 `AI-Session-Hub-v1.0.0-universal-macos.zip` 并解压
2. 把 **AI Session Hub.app** 拖入「应用程序」文件夹
3. 首次打开:**右键 App → 打开 → 再点「打开」**(个人开发未做 Apple 公证,放行一次即可),或在终端执行:

```bash
xattr -dr com.apple.quarantine "/Applications/AI Session Hub.app"
```

要求:macOS 13+;Universal 二进制(Apple Silicon / Intel 均可);App 自包含,只需系统自带 Python 3。

### 方式二:源码构建

```bash
git clone https://github.com/harrylianghuan/ai-session-hub.git
cd ai-session-hub
./build.sh && open AISessionHub.app
```

## 为什么做这个

用 Claude Code / Codex CLI 干活的人,终端里很快就会散落十几个会话。它们:

- 偷偷吃内存(单个 claude 会话可以吃 100-300MB)
- 重启终端 / 重启电脑后,要手动一个个 `--resume` 找回来
- 没人知道哪个是哪个

AI Session Hub 把这些"野生"会话收编:一个窗口看清全部,重启前一键保存、重启后一键恢复。

## 功能

| 功能 | 说明 |
|---|---|
| 📊 实时监控 | 每 5s 刷新各会话 CPU / 内存 / 运行时长,CPU>30% 变红 |
| 🗂 按 Agent 分组 | 选项卡切换 Claude Code / Codex / Gemini 等产品,点谁显示谁 |
| 💬 会话摘要 | 自动读取每个会话最近一条对话,一眼认出"这是哪个会话" |
| ♻️ 闲置回收 | 一键结束超过 24h 没有新消息的会话进程,释放内存(历史不丢) |
| 📜 历史启动器 | 列出最近 40 个会话(含已结束的),双击复活,自动 `--resume` |
| 💾 快照恢复 | 保存 (agent, 会话ID, 工作目录) → 重启后一键在 iTerm2 全部拉回 |
| 📌 菜单栏常驻 | 菜单栏图标实时显示合计资源,内存超水位自动告警 |
| 🖥️ tmux 模式 | 恢复到 tmux(现场不中断)或直接新建 agent 会话(需 tmux) |

## 支持的 Agent

| 级别 | Agent | 能力 |
|---|---|---|
| 深度 | Claude Code、Codex CLI | 会话识别 + 摘要 + 精确 resume 恢复 |
| 标准 | Gemini CLI、OpenCode、Amp、Cursor Agent、Copilot CLI、Qwen Code、Aider、Crush、Goose | 进程识别 + 资源监控 + 快照恢复(原目录重启) |

标准级 agent 装了就会自动出现在面板里,无需配置。新增支持只需在后端 `AGENTS` 注册表加一行。

## 构建与运行

依赖:Xcode Command Line Tools(`xcode-select --install`)、Python 3(系统自带即可,无需 pip 依赖)。

```bash
./build.sh          # 编译 + 组装 .app + ad-hoc 签名
open AISessionHub.app
```

后端也可以单独命令行使用:

```bash
python3 ai_sessions.py list              # 会话列表(JSON)
python3 ai_sessions.py save              # 保存快照
python3 ai_sessions.py restore           # 恢复到 iTerm2
python3 ai_sessions.py restore --tmux    # 恢复到 tmux
python3 ai_sessions.py history           # 历史会话列表
python3 ai_sessions.py kill-idle --list  # 预览闲置会话(不杀)
python3 ai_sessions.py resume claude <目录> <会话ID>   # 复活单个会话
```

## 工作原理

**对话历史本来就落盘**:`~/.claude/projects/` 和 `~/.codex/sessions/` 会实时追加每条消息。所以"保存会话"只需记录 `(agent, session_id, 工作目录)` 三元组;恢复 = 在对应目录执行 `claude --resume <id>` / `codex resume <id>`。

会话识别用两个启发式:
1. 进程命令行里的 `--resume <uuid>`(显式恢复的会话)
2. **进程启动时间 ≈ 会话文件创建时间**对齐(新开的会话)

工具本身零网络、零遥测,所有数据留在本机。

## 隐私设计

- 快照只存元数据(路径 / 会话ID / 摘要前100字),存在本机 `~/ai-session-manager/snapshots/`
- `.gitignore` 默认排除 `snapshots/`,防止误提交
- 不读取、不上传任何会话完整内容

## 已知限制

- 正在执行中的命令/工具任务,恢复后不会续跑(对话历史完整保留)
- 恢复时终端滚动缓冲、未发送的输入框草稿会丢失
- `codex resume <id>` 需要 Codex CLI 较新版本
- 同一目录同时开多个全新会话时,session 匹配采用启发式,极小概率错配

## 致谢

Agent 品牌标识来自 [simple-icons](https://simple-icons.org)(各商标归其所有者)。
仅为个人本地工具用途,与 Anthropic / OpenAI / Google 无关联。

## License

MIT
