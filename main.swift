// AI Session Hub v2 — SwiftUI 深色版
// 管理 iTerm2 里的 claude / codex 会话:实时资源占用 / 一键保存 / 一键恢复

import SwiftUI
import AppKit

// MARK: - 数据层

struct SessionData: Decodable {
    struct S: Decodable, Identifiable {
        let pid: Int
        let tty: String
        let cpu: Double
        let mem_mb: Double
        let age: String
        let tool: String
        let session_id: String
        let match: String
        var cwd: String
        var label: String
        var digest: String?
        let last_active: Double?
        var title: String?
        let title_source: String?
        let pinned: Bool?
        var id: Int { pid }
        var pinKey: String { session_id.isEmpty ? "\(label)|\(cwd)" : session_id }
        var displayTitle: String { (title?.isEmpty == false) ? title! : label }
        var isIdle: Bool {
            guard let la = last_active, la > 0 else { return false }
            return Date().timeIntervalSince1970 - la > 86400
        }
        var idleDays: Double {
            max(0, Date().timeIntervalSince1970 - (last_active ?? 0)) / 86400
        }
    }
    struct T: Decodable {
        let count: Int
        let cpu: Double
        let mem_mb: Double
    }
    let sessions: [S]
    let totals: T
}

struct HistoryData: Decodable {
    struct H: Decodable, Identifiable {
        let session_id: String
        let tool: String
        var cwd: String
        var digest: String?
        var hl: [[String]]?   // 搜索结果的结构化高亮片段 [["t",前文],["h",关键词],["t",后文]]
        let last_active: Double
        let size_mb: Double
        let alive: Bool
        var label: String
        var title: String?
        let title_source: String?
        var id: String { session_id }
        var displayTitle: String { (title?.isEmpty == false) ? title! : label }
    }
    let sessions: [H]
}

func fmtAgo(_ ts: Double) -> String {
    let s = Date().timeIntervalSince1970 - ts
    if s < 3600 { return "\(Int(s / 60))m 前" }
    if s < 86400 { return String(format: "%.1fh 前", s / 3600) }
    return String(format: "%.1fd 前", s / 86400)
}

struct TrashItem: Decodable, Identifiable {
    let sid: String
    let tool: String
    let cwd: String?
    let title: String?
    let deleted_at: String
    let size_mb: Double
    var id: String { sid }
}

struct TrashList: Decodable {
    let sessions: [TrashItem]
}

func pythonPath() -> String {
    let candidates = [
        "/opt/homebrew/bin/python3.13",
        "/opt/homebrew/bin/python3.11",
        "/opt/homebrew/bin/python3",
        "/Library/Developer/CommandLineTools/usr/bin/python3",
        "/usr/bin/python3",
    ]
    return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? "/usr/bin/python3"
}

// MARK: - 演示模式(AI_HUB_DEMO=1):README 截图用虚构数据,避免泄露真实会话
let isDemoMode = ProcessInfo.processInfo.environment["AI_HUB_DEMO"] == "1"

let demoProjects = ["demo-project", "api-server", "docs", "cli-tool", "web-app", "data-pipeline"]
let demoDigests = [
    "🤖 Fixed the pagination glitch — React Query's staleTime was the culprit…",
    "🙋 Can you add retry logic to the sync worker?",
    "🤖 Middleware error branches covered, tests at 87%…",
    "🤖 OpenAPI spec draft for v2 is ready for review…",
    "🤖 Refactored the auth module into strategy classes…",
    "🤖 Cobra subcommand skeleton done, config tests next…",
]

func demoSessions(_ arr: [SessionData.S]) -> [SessionData.S] {
    guard isDemoMode else { return arr }
    return arr.enumerated().map { i, s in
        var s2 = s
        let n = demoProjects[i % demoProjects.count]
        s2.title = ""
        s2.label = "\(s.tool)@\(n)"
        s2.cwd = "/Users/you/projects/\(n)"
        s2.digest = demoDigests[i % demoDigests.count]
        return s2
    }
}

func demoHistory(_ arr: [HistoryData.H]) -> [HistoryData.H] {
    guard isDemoMode else { return arr }
    return arr.enumerated().map { i, h in
        var h2 = h
        let n = demoProjects[i % demoProjects.count]
        h2.title = ""
        h2.label = "\(h.tool)@\(n)"
        h2.cwd = "/Users/you/projects/\(n)"
        let dg = demoDigests[i % demoDigests.count]
        h2.digest = dg
        // 演示模式的高亮片段:把 "retry" 标为命中词,展示搜索高亮效果
        if let r = dg.range(of: "retry") {
            h2.hl = [["t", String(dg[dg.startIndex..<r.lowerBound])],
                     ["h", "retry"],
                     ["t", String(dg[r.upperBound...])]]
        } else {
            h2.hl = [["t", dg]]
        }
        return h2
    }
}

/// 后端脚本定位:优先 .app 内置(二进制分发自包含),其次开发目录
func backendScriptPath() -> String {
    if let url = Bundle.main.resourceURL?.appendingPathComponent("ai_sessions.py"),
       FileManager.default.fileExists(atPath: url.path) {
        return url.path
    }
    return NSHomeDirectory() + "/ai-session-manager/ai_sessions.py"
}

@discardableResult
func runHelper(_ args: [String]) -> String {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: pythonPath())
    task.arguments = ["-S", backendScriptPath()] + args
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = Pipe()
    do {
        try task.run()
        task.waitUntilExit()
    } catch {
        return "[!] 后端启动失败: \(error.localizedDescription)"
    }
    return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
}

// MARK: - 视图模型

@MainActor
final class HubVM: ObservableObject {
    static let shared = HubVM()
    @Published var sessions: [SessionData.S] = []
    @Published var totals = SessionData.T(count: 0, cpu: 0, mem_mb: 0)
    @Published var status = "加载中…"
    @Published var selectedPid: Int?
    @Published var loading = false
    @Published var history: [HistoryData.H] = []
    @Published var selectedHist: String?
    @Published var activeTool = ""
    @Published var activeHistTool = ""
    private var busy = false
    private var lastRaw = ""
    private var tick = 0
    @Published var cpuHist: [Double] = []
    @Published var memHist: [Double] = []

    private func appendTotals() {
        cpuHist.append(totals.cpu)
        memHist.append(totals.mem_mb)
        if cpuHist.count > 72 { cpuHist.removeFirst(cpuHist.count - 72) }  // ~6 分钟 @5s
        if memHist.count > 72 { memHist.removeFirst(memHist.count - 72) }
    }

    /// 内存趋势的参考上限(随峰值缓涨不回缩,刻度稳定可读)
    var memSparkMax: Double {
        let peak = memHist.max() ?? 0
        var ref = max(peak * 1.25, 1024)
        ref = (ref / 256).rounded(.up) * 256  // 取整到 256 的倍数
        return ref
    }
    private var lastAutoSave = Date.distantPast
    private var itermAlive = true

    private init() {
        // 关闭最后一个常规窗口 → 退到菜单栏模式(不占 Dock);菜单栏可随时唤回
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                let regular = NSApp.windows.filter { $0.canBecomeMain && $0.isVisible }
                if regular.isEmpty, NSApp.activationPolicy() == .regular {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
        // 前台 5s 刷新;应用处于后台时降频到 ~30s,几乎零开销
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            Task { @MainActor in
                let vm = HubVM.shared
                vm.tick += 1
                if NSApp.isActive || vm.tick % 6 == 0 {
                    vm.refresh()
                }
                // 自动快照:每 10 分钟一份,滚动保留;iTerm2 退出瞬间补一份
                if Date().timeIntervalSince(vm.lastAutoSave) > 600 {
                    vm.lastAutoSave = Date()
                    vm.autoSave()
                }
                let nowAlive = NSWorkspace.shared.runningApplications.contains {
                    $0.bundleIdentifier == "com.googlecode.iterm2"
                }
                if vm.itermAlive && !nowAlive && !vm.sessions.isEmpty {
                    vm.autoSave()  // iTerm2 刚退出——抢在用户重启前留一份最新快照
                }
                vm.itermAlive = nowAlive
            }
        }
    }

    func autoSave() {
        DispatchQueue.global(qos: .utility).async { _ = runHelper(["save", "--auto"]) }
    }

    func focus(tty: String) {
        status = "🖥️ 正在定位 \(tty)…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runHelper(["focus", tty])
            DispatchQueue.main.async { self?.status = "✅ 已在 iTerm2 定位 \(tty)" }
        }
    }

    func rename(key: String, title: String) {
        status = title.isEmpty ? "🗑️ 正在清除命名…" : "✏️ 正在保存命名…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = runHelper(["rename", key, title])
            DispatchQueue.main.async {
                self?.status = out.isEmpty ? "✅ 完成" : String(out.suffix(120))
                self?.refresh()
                self?.loadHistory()
            }
        }
    }

    @Published var trashItems: [TrashItem] = []

    func loadTrash() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let out = runHelper(["trash-list"])
            DispatchQueue.main.async {
                self?.trashItems = (try? JSONDecoder().decode(TrashList.self, from: Data(out.utf8)))?.sessions ?? []
            }
        }
    }

    func trash(tool: String, cwd: String, sid: String) {
        status = "🗑️ 正在移入回收站…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = runHelper(["trash", tool, cwd, sid])
            DispatchQueue.main.async {
                self?.status = out.isEmpty ? "✅ 已移入回收站" : String(out.suffix(120))
                self?.loadHistory()
                self?.loadTrash()
            }
        }
    }

    func trashRestore(_ sid: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runHelper(["trash-restore", sid])
            DispatchQueue.main.async {
                self?.status = "♻️ 已恢复会话"
                self?.loadHistory()
                self?.loadTrash()
            }
        }
    }

    func trashPurge(_ sid: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runHelper(["trash-purge", sid])
            DispatchQueue.main.async {
                self?.status = "已彻底删除"
                self?.loadHistory()
                self?.loadTrash()
            }
        }
    }

    func trashEmpty() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runHelper(["trash-empty"])
            DispatchQueue.main.async {
                self?.status = "回收站已清空"
                self?.loadTrash()
            }
        }
    }

    func pin(key: String, on: Bool) {
        status = on ? "📌 已置顶" : "📌 已取消置顶"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runHelper(["pin", key, on ? "1" : "0"])
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    func preview(tool: String, cwd: String, sid: String, done: @escaping ([PreviewMsg]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let out = runHelper(["preview", tool, cwd, sid])
            let msgs = (try? JSONDecoder().decode([PreviewMsg].self, from: Data(out.utf8))) ?? []
            DispatchQueue.main.async { done(msgs) }
        }
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let out = runHelper(["list"])
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if out == self.lastRaw, !out.isEmpty {
                    self.appendTotals()  // 数据持平也记点(趋势图保持时间连续)
                    return
                }
                self.lastRaw = out
                guard let data = out.data(using: .utf8),
                      let parsed = try? JSONDecoder().decode(SessionData.self, from: data) else {
                    self.status = "❌ 后端异常: \(out.prefix(120))"
                    return
                }
                self.sessions = demoSessions(parsed.sessions)
                self.totals = parsed.totals
                self.appendTotals()
                if self.activeTool.isEmpty || !parsed.sessions.contains(where: { $0.tool == self.activeTool }) {
                    self.activeTool = self.groupedSessions.first?.tool ?? ""
                }
                if let sel = self.selectedPid, !parsed.sessions.contains(where: { $0.pid == sel }) {
                    self.selectedPid = nil
                }
                self.status = "每 5s 自动刷新 · 双击行复制会话 ID"
            }
        }
    }

    func save() {
        status = "💾 正在保存快照…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = runHelper(["save"]).trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                self?.status = out.hasPrefix("/") ? "✅ 快照已保存 → \(out)" : "❌ 保存失败: \(out)"
            }
        }
    }

    func restore(useTmux: Bool, only: [String] = []) {
        status = useTmux ? "▶️ 正在恢复到 tmux…" : "▶️ 正在恢复(将激活 iTerm2)…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var args = ["restore"]
            if !only.isEmpty { args += ["--only", only.joined(separator: ",")] }
            if useTmux { args.append("--tmux") }
            let out = runHelper(args)
            DispatchQueue.main.async {
                self?.status = out.isEmpty ? "✅ 恢复完成" : String(out.suffix(200))
                self?.refresh()
            }
        }
    }

    func newInTmux(tool: String, cwd: String) {
        status = "➕ 正在 tmux 中新建 \(tool) 会话…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = runHelper(["new", tool, cwd])
            DispatchQueue.main.async {
                self?.status = out.isEmpty ? "✅ 已新建" : String(out.suffix(200))
                self?.refresh()
            }
        }
    }

    func terminate(_ s: SessionData.S) {
        status = "正在结束 \(s.label)…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = runHelper(["kill", String(s.pid)])
            DispatchQueue.main.async {
                self?.status = out.isEmpty ? "已发送结束信号 → \(s.label)" : out
                self?.refresh()
            }
        }
    }

    func copyId(_ s: SessionData.S) {
        guard !s.session_id.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s.session_id, forType: .string)
        status = "📋 已复制 \(s.label) 的会话 ID"
    }

    func loadHistory() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let out = runHelper(["history"])
            DispatchQueue.main.async {
                guard let self,
                      let data = out.data(using: .utf8),
                      let parsed = try? JSONDecoder().decode(HistoryData.self, from: data) else { return }
                self.history = demoHistory(parsed.sessions)
                if self.activeHistTool.isEmpty || !parsed.sessions.contains(where: { $0.tool == self.activeHistTool }) {
                    self.activeHistTool = self.groupedHistory.first?.tool ?? ""
                }
            }
        }
    }

    func killIdle() {
        status = "♻️ 正在回收闲置会话…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = runHelper(["kill-idle"])
            DispatchQueue.main.async {
                self?.status = out.isEmpty ? "✅ 完成" : String(out.suffix(300))
                self?.refresh()
            }
        }
    }

    func resume(_ h: HistoryData.H) {
        status = "▶️ 正在复活 \(h.label)…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = runHelper(["resume", h.tool, h.cwd, h.session_id])
            DispatchQueue.main.async {
                self?.status = out.isEmpty ? "✅ 已在 iTerm2 打开" : String(out.suffix(200))
            }
        }
    }

    var idleCount: Int { sessions.filter(\.isIdle).count }

    // MARK: 全文搜索
    @Published var searchText = ""
    @Published var searchResults: [HistoryData.H]?
    @Published var searching = false
    private var searchTask: Task<Void, Never>?

    func search(_ q: String) {
        searchTask?.cancel()
        guard !q.isEmpty else {
            searchResults = nil
            searching = false
            return
        }
        searching = true
        let query = q
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)  // 输入防抖
            guard !Task.isCancelled else { return }
            let out = runHelper(["search", query])
            await MainActor.run {
                guard let self, self.searchText == query else { return }
                self.searching = false
                if let data = out.data(using: .utf8),
                   let parsed = try? JSONDecoder().decode(HistoryData.self, from: data) {
                    self.searchResults = parsed.sessions
                    self.status = "🔍 「\(query)」命中 \(parsed.sessions.count) 个会话(最近 14 天)"
                }
            }
        }
    }

    var groupedSessions: [AgentGroup] {
        var dict: [String: [SessionData.S]] = [:]
        for s in sessions { dict[s.tool, default: []].append(s) }
        let order = ["claude", "codex", "gemini", "opencode", "amp", "cursor-agent",
                     "copilot", "qwen", "aider", "crush", "goose"]
        return dict
            .map { AgentGroup(tool: $0.key, sessions: $0.value.sorted { $0.cpu > $1.cpu }) }
            .sorted { (order.firstIndex(of: $0.tool) ?? 99) < (order.firstIndex(of: $1.tool) ?? 99) }
    }

    var groupedHistory: [HGroup] {
        var dict: [String: [HistoryData.H]] = [:]
        for h in history { dict[h.tool, default: []].append(h) }
        let order = ["claude", "codex", "gemini", "opencode", "amp", "cursor-agent",
                     "copilot", "qwen", "aider", "crush", "goose"]
        return dict
            .map { HGroup(tool: $0.key, items: $0.value) }
            .sorted { (order.firstIndex(of: $0.tool) ?? 99) < (order.firstIndex(of: $1.tool) ?? 99) }
    }
}

// MARK: - 配色与小组件

extension Color {
    static let bgDeep = Color(red: 0.09, green: 0.10, blue: 0.13)
    static let cardBg = Color.white.opacity(0.055)
    static let cardStroke = Color.white.opacity(0.09)
    static let claude = Color(red: 0.85, green: 0.47, blue: 0.34)   // Claude 官方橙 #D97757
    static let codex = Color(red: 0.95, green: 0.94, blue: 0.93)    // OpenAI 标识,深色 UI 用暖白
    static let ok = Color(red: 0.35, green: 0.82, blue: 0.45)
    static let warn = Color(red: 0.95, green: 0.70, blue: 0.25)
    static let danger = Color(red: 0.92, green: 0.35, blue: 0.35)

    static func load(_ ratio: Double) -> Color {
        ratio > 0.55 ? .danger : (ratio > 0.25 ? .warn : .ok)
    }
}

// Agent 元信息注册表(与后端 AGENTS 对应);logo = Resources/icons 里的官方标识 SVG
let AGENT_META: [String: (name: String, color: Color, letter: String, logo: String?)] = [
    "claude": ("Claude Code", .claude, "C", "claude"),
    "codex": ("Codex CLI", .codex, "X", "codex"),
    "gemini": ("Gemini CLI", Color(red: 0.48, green: 0.62, blue: 0.96), "G", "gemini"),
    "opencode": ("OpenCode", Color(red: 0.62, green: 0.42, blue: 0.92), "O", "opencode"),
    "amp": ("Amp", Color(red: 0.92, green: 0.48, blue: 0.72), "A", "amp"),
    "cursor-agent": ("Cursor Agent", Color(red: 0.42, green: 0.82, blue: 0.45), "Cu", "cursor"),
    "copilot": ("Copilot CLI", Color(red: 0.55, green: 0.55, blue: 0.62), "⌘", nil),
    "qwen": ("Qwen Code", Color(red: 0.75, green: 0.48, blue: 0.30), "Q", nil),
    "aider": ("Aider", Color(red: 0.88, green: 0.62, blue: 0.20), "Ai", nil),
    "crush": ("Crush", Color(red: 0.55, green: 0.85, blue: 0.75), "Kr", nil),
    "goose": ("Goose", Color(red: 0.92, green: 0.76, blue: 0.30), "Go", nil),
]

func agentMeta(_ tool: String) -> (name: String, color: Color, letter: String, logo: String?) {
    AGENT_META[tool] ?? (tool, Color(white: 0.55), "?", nil)
}

/// 芯片栏展示的全部 agent(固定顺序)
let ALL_TOOLS = ["claude", "codex", "gemini", "opencode", "amp", "cursor-agent",
                 "copilot", "qwen", "aider", "crush", "goose"]

struct StatCard: View {
    let value: String
    let label: String
    let tint: Color
    var spark: [Double]? = nil
    var sparkMax: Double? = nil
    var sparkMaxLabel: String = ""
    var bars: [(mem: Double, tool: String)]? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 8) {
                Text(value)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                Spacer(minLength: 4)
                if let bars {
                    MiniBars(entries: bars)
                        .frame(width: 94, height: 28)
                } else if let spark {
                    Sparkline(values: spark, tint: tint, maxRef: sparkMax, maxLabel: sparkMaxLabel)
                        .frame(width: 94, height: 28)
                }
            }
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 11).fill(Color.cardBg))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.cardStroke))
    }
}

/// 迷你趋势折线:渐变填充 + 网格线 + 参考上限刻度(直观看总量)
struct Sparkline: View {
    let values: [Double]
    let tint: Color
    var maxRef: Double? = nil     // 固定参考上限(CPU=100);nil 则用自身峰值
    var maxLabel: String = ""     // 右上角刻度标注
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let mx = maxRef ?? max(values.max() ?? 1, 0.001)
            ZStack(alignment: .topTrailing) {
                if values.count > 1 {
                    // 参考网格(25% / 50% / 75%)
                    Path { p in
                        for frac in [0.25, 0.5, 0.75] {
                            let y = h - 2 - (h - 5) * frac
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: w, y: y))
                        }
                    }
                    .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                    let pts = values.enumerated().map { (i, v) -> CGPoint in
                        CGPoint(x: w * CGFloat(i) / CGFloat(values.count - 1),
                                y: h - 2 - (h - 5) * CGFloat(min(v / mx, 1)))
                    }
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: h))
                        pts.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: h))
                    }
                    .fill(LinearGradient(colors: [tint.opacity(0.32), tint.opacity(0.02)],
                                         startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: pts[0])
                        pts.dropFirst().forEach { p.addLine(to: $0) }
                    }
                    .stroke(tint, lineWidth: 1.3)
                } else {
                    Text("采集中…")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if !maxLabel.isEmpty {
                    Text(maxLabel)
                        .font(.system(size: 7.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .offset(x: -1, y: -2)
                }
            }
        }
    }
}

/// 活跃会话柱状图:一柱一会话(高=内存,色=agent)
struct MiniBars: View {
    let entries: [(mem: Double, tool: String)]
    var body: some View {
        GeometryReader { g in
            let mx = max(entries.map(\.mem).max() ?? 1, 1)
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(entries.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(agentMeta(entries[i].tool).color.opacity(0.85))
                        .frame(height: max(2, (g.size.height - 2) * CGFloat(min(entries[i].mem / mx, 1))))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

struct LoadBar: View {
    let ratio: Color
    let width: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(ratio)
                    .frame(width: max(3, min(1, width) * g.size.width))
            }
        }
        .frame(height: 4)
    }
}

struct HubButtonStyle: ButtonStyle {
    let tint: Color
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background {
                if filled {
                    RoundedRectangle(cornerRadius: 9).fill(
                        LinearGradient(colors: [tint.opacity(0.9), tint.opacity(0.62)],
                                       startPoint: .top, endPoint: .bottom))
                } else {
                    RoundedRectangle(cornerRadius: 9).fill(tint.opacity(0.10))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(tint.opacity(filled ? 0 : 0.45)))
            .foregroundStyle(filled ? Color.black.opacity(0.85) : tint)
            .contentShape(RoundedRectangle(cornerRadius: 9))
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

// MARK: - 会话行

struct ToolBadge: View {
    let tool: String
    var size: CGFloat = 40
    var body: some View {
        let meta = agentMeta(tool)
        ZStack {
            RoundedRectangle(cornerRadius: size / 5)
                .fill(LinearGradient(colors: [meta.color, meta.color.opacity(0.65)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
            Text(meta.letter)
                .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                .foregroundStyle(.black.opacity(0.85))
        }
    }
}

/// 官方品牌标识(.Resources/icons/*.svg);NSImage 静态缓存,避免每次刷新重复解析 SVG
struct AgentLogo: View {
    let tool: String
    var size: CGFloat = 36

    private static let cache = NSCache<NSString, NSImage>()

    private static func cachedImage(_ tool: String) -> NSImage? {
        let key: NSString = (agentMeta(tool).logo ?? "") as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let logo = agentMeta(tool).logo,
              let url = Bundle.main.resourceURL?.appendingPathComponent("icons/\(logo).svg"),
              let img = NSImage(contentsOf: url) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }

    var body: some View {
        if let img = Self.cachedImage(tool) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            ToolBadge(tool: tool, size: size)
        }
    }
}

/// 行内小操作按钮(带 tooltip,悬停有底色反馈)
func rowAction(_ icon: String, help tip: String, tint: Color = Color(white: 0.72),
               action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: icon)
            .font(.system(size: 12, weight: .medium))
            .frame(width: 25, height: 24)
            .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .foregroundStyle(tint)
    .help(tip)
}

struct SessionRow: View {
    let s: SessionData.S
    let selected: Bool
    let onSelect: () -> Void
    let onCopy: () -> Void
    var onRename: () -> Void = {}
    var onKill: () -> Void = {}
    @State private var hover = false
    @State private var previewMsgs: [PreviewMsg] = []
    @State private var previewOn = false
    @State private var loadingPreview = false
    @State private var openTask: DispatchWorkItem?
    @State private var closeTask: DispatchWorkItem?
    @State private var hoveringRow = false
    @State private var hoveringPopover = false

    /// 摘要进入:500ms 防抖后打开(扫过列表不误触);打开即显示加载态
    private func hoverDigest(_ over: Bool) {
        guard over, !previewOn, !s.session_id.isEmpty else { return }
        let task = DispatchWorkItem {
            previewMsgs = []
            loadingPreview = true
            previewOn = true  // 立即弹出加载动画,数据到位后替换
            loadPreview()
        }
        openTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: task)
    }

    /// 行或弹窗离开:450ms 宽限期,期间鼠标可滑入弹窗;两处都不悬停才关闭
    private func scheduleClose() {
        openTask?.cancel()
        let task = DispatchWorkItem {
            if !hoveringRow && !hoveringPopover { previewOn = false }
        }
        closeTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: task)
    }

    private func cancelClose() {
        closeTask?.cancel()
        closeTask = nil
    }

    private func loadPreview() {
        HubVM.shared.preview(tool: s.tool, cwd: s.cwd, sid: s.session_id) { msgs in
            previewMsgs = msgs
            loadingPreview = false
            if msgs.isEmpty { previewOn = false }
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            AgentLogo(tool: s.tool, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(s.displayTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if s.title_source == "manual" {
                        Image(systemName: "pencil.circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Color.warn.opacity(0.85))
                            .help("手动命名")
                    }
                    Text("终端 " + s.tty)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                    if s.match == "none" {
                        Text("💬 尚无对话")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .help("该窗口还没有发过消息,未产生会话文件;发第一条消息后自动出现摘要")
                    }
                    if s.isIdle {
                        Text(String(format: "闲置 %.1f 天", s.idleDays))
                            .font(.system(size: 10))
                            .foregroundStyle(Color.warn)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.warn.opacity(0.12)))
                    }
                }
                if let d = s.digest, !d.isEmpty {
                    Text(d)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary.opacity(0.85))
                        .lineLimit(1).truncationMode(.tail)
                        .padding(.vertical, 1)
                        .onHover { over in hoverDigest(over) }
                }
                HStack(spacing: 6) {
                    Text(s.label)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Text("·").foregroundStyle(.tertiary)
                    Text(s.cwd)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 6) {
                    LoadBar(ratio: Color.load(s.cpu / 100), width: s.cpu / 100).frame(width: 56)
                    Text("CPU " + String(format: "%.1f%%", s.cpu))
                        .font(.system(size: 11, design: .monospaced).monospacedDigit())
                        .foregroundStyle(s.cpu > 30 ? Color.danger : (s.cpu > 10 ? Color.warn : .primary))
                        .frame(width: 76, alignment: .trailing)
                }
                HStack(spacing: 6) {
                    Text("进程号 \(s.pid)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Text("内存 " + String(format: "%.0f MB", s.mem_mb))
                        .font(.system(size: 11, design: .monospaced).monospacedDigit())
                        .foregroundStyle(s.mem_mb > 200 ? Color.warn : .secondary)
                        .frame(width: 92, alignment: .trailing)
                }
            }
            Text("⏱ " + s.age)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.tertiary)
                .frame(width: 56, alignment: .trailing)
            // 行内操作按钮:常驻淡显,悬停/选中时高亮
            HStack(spacing: 0) {
                rowAction(s.pinned == true ? "pin.fill" : "pin",
                          help: s.pinned == true ? "取消置顶" : "置顶会话",
                          tint: s.pinned == true ? Color.warn : Color(white: 0.72)) {
                    HubVM.shared.pin(key: s.pinKey, on: s.pinned != true)
                }
                rowAction("pencil", help: "重命名会话") { onRename() }
                rowAction("arrow.right.circle", help: "跳转到 iTerm2 对应标签页") {
                    HubVM.shared.focus(tty: s.tty)
                }
                rowAction("folder", help: "在 Finder 打开工作目录") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: s.cwd))
                }
                rowAction("stop.circle", help: "结束会话(历史保留)", tint: Color.danger.opacity(0.85)) { onKill() }
            }
            .opacity(hover || selected ? 1 : 0.32)
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(selected ? Color.claude.opacity(0.10) : (hover ? Color.cardBg : Color.cardBg.opacity(0.5)))
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(
            selected ? Color.claude.opacity(0.45) : Color.cardStroke.opacity(0.6)))
        .overlay(alignment: .leading) {  // 置顶标记:卡片左缘橙色竖条
            if s.pinned == true {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.warn.opacity(0.9))
                    .frame(width: 3)
                    .padding(.vertical, 8)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { onSelect() }
        .onTapGesture(count: 2) { onCopy() }
        .onHover { over in
            hover = over
            hoveringRow = over
            if over { cancelClose() } else { scheduleClose() }
        }
        .popover(isPresented: $previewOn, arrowEdge: .bottom) {
            PreviewPopover(msgs: previewMsgs, label: s.displayTitle, loading: loadingPreview)
                .onHover { over in
                    hoveringPopover = over
                    if over { cancelClose() } else { scheduleClose() }
                }
        }
    }
}

// MARK: - 历史会话行

struct HistoryRow: View {
    let h: HistoryData.H
    let selected: Bool
    let onSelect: () -> Void
    let onResume: () -> Void
    var onRename: () -> Void = {}
    var onTrash: () -> Void = {}
    @State private var hover = false
    @State private var previewMsgs: [PreviewMsg] = []
    @State private var previewOn = false
    @State private var loadingPreview = false
    @State private var openTask: DispatchWorkItem?
    @State private var closeTask: DispatchWorkItem?
    @State private var hoveringRow = false
    @State private var hoveringPopover = false

    private func hoverDigest(_ over: Bool) {
        guard over, !previewOn else { return }
        let task = DispatchWorkItem {
            previewMsgs = []
            loadingPreview = true
            previewOn = true
            loadPreview()
        }
        openTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: task)
    }

    private func scheduleClose() {
        openTask?.cancel()
        let task = DispatchWorkItem {
            if !hoveringRow && !hoveringPopover { previewOn = false }
        }
        closeTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: task)
    }

    private func cancelClose() {
        closeTask?.cancel()
        closeTask = nil
    }

    private func loadPreview() {
        HubVM.shared.preview(tool: h.tool, cwd: h.cwd, sid: h.session_id) { msgs in
            previewMsgs = msgs
            loadingPreview = false
            if msgs.isEmpty { previewOn = false }
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            AgentLogo(tool: h.tool, size: 34).opacity(h.alive ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Text(h.displayTitle).font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        if h.title_source == "manual" {
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(Color.warn.opacity(0.85))
                        }
                    }
                    Text(h.alive ? "🟢 运行中" : "⚪ 已结束")
                        .font(.system(size: 10))
                        .foregroundStyle(h.alive ? Color.ok : Color(white: 0.45))
                }
                if let hl = h.hl, !hl.isEmpty {
                    HighlightedText(parts: hl)
                } else {
                    Text((h.digest ?? "").isEmpty ? "(无对话内容)" : h.digest!)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary.opacity(0.85))
                        .lineLimit(1).truncationMode(.tail)
                        .onHover { over in hoverDigest(over) }
                }
                Text("📁 \(h.cwd) · 记录 \(String(format: "%.1f", h.size_mb)) MB")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text("活动 " + fmtAgo(h.last_active))
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.tertiary)
                .frame(width: 96, alignment: .trailing)
            HStack(spacing: 0) {
                rowAction("arrow.uturn.backward.circle", help: "复活此会话(iTerm2 打开并恢复)",
                          tint: Color.claude.opacity(0.9)) { onResume() }
                rowAction("pencil", help: "重命名会话") { onRename() }
                if !h.alive {  // 运行中的会话禁止删除(进程还在写文件)
                    rowAction("trash", help: "移入回收站", tint: Color.danger.opacity(0.8)) { onTrash() }
                }
            }
            .opacity(hover || selected ? 1 : 0.32)
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(selected ? Color.claude.opacity(0.10) : (hover ? Color.cardBg : Color.cardBg.opacity(0.5)))
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(
            selected ? Color.claude.opacity(0.45) : Color.cardStroke.opacity(0.6)))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { onSelect() }
        .onTapGesture(count: 2) { onResume() }
        .onHover { over in
            hover = over
            hoveringRow = over
            if over { cancelClose() } else { scheduleClose() }
        }
        .popover(isPresented: $previewOn, arrowEdge: .bottom) {
            PreviewPopover(msgs: previewMsgs, label: h.displayTitle, loading: loadingPreview)
                .onHover { over in
                    hoveringPopover = over
                    if over { cancelClose() } else { scheduleClose() }
                }
        }
    }
}

// MARK: - Agent 选项卡

/// 紧凑下拉胶囊(排序/筛选用),风格与 agent 芯片一致
func chipMenu(prefix: String, options: [String], selection: Binding<Int>) -> some View {
    Menu {
        ForEach(options.indices, id: \.self) { i in
            Button {
                selection.wrappedValue = i
            } label: {
                if selection.wrappedValue == i {
                    Label(options[i], systemImage: "checkmark")
                } else {
                    Text(options[i])
                }
            }
        }
    } label: {
        HStack(spacing: 4) {
            Text(selection.wrappedValue == 0 ? prefix : "\(prefix)·\(options[selection.wrappedValue])")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.down")
                .font(.system(size: 7.5, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.12)))
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
}

struct AgentChips: View {
    let items: [(tool: String, count: Int)]
    @Binding var active: String
    var trailing: AnyView? = nil  // 填充右侧空区(如排序/筛选菜单)

    var body: some View {
        let sorted = items.sorted { $0.count > $1.count }  // 有会话的优先露出
        // 按可用宽度自适应芯片数量:宽屏多显示,窄屏自动收进「+N」,整行始终充满无空隙
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: max(sorted.count, 1), through: 1, by: -1)), id: \.self) { n in
                chipRow(Array(sorted.prefix(n)), rest: Array(sorted.dropFirst(n)))
            }
        }
    }

    private func chipRow(_ visible: [(tool: String, count: Int)], rest: [(tool: String, count: Int)]) -> some View {
        HStack(spacing: 8) {
                ForEach(visible, id: \.tool) { item in
                    let meta = agentMeta(item.tool)
                    let on = active == item.tool
                    let dim = item.count == 0  // 无会话的 agent:灰显但可点,让人知道支持哪些
                    Button {
                        active = item.tool
                    } label: {
                        HStack(spacing: 7) {
                            AgentLogo(tool: item.tool, size: 19)
                            Text(meta.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(on ? meta.color : (dim ? Color.secondary.opacity(0.6) : .primary))
                            Text("\(item.count)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(on ? meta.color : .secondary)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(on ? meta.color.opacity(0.18) : Color.white.opacity(0.07)))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .opacity(dim && !on ? 0.55 : 1)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(on ? meta.color.opacity(0.16) : Color.white.opacity(0.04)))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(on ? meta.color : Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
            Spacer(minLength: 0)  // 右侧内容推到边缘,两端对齐
            if let trailing {
                trailing
            }
            if !rest.isEmpty {
                Menu {
                    ForEach(rest, id: \.tool) { item in
                        Button {
                            active = item.tool
                        } label: {
                            Label("\(agentMeta(item.tool).name) · \(item.count)",
                                  systemImage: item.count > 0 ? "circle.fill" : "circle")
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .semibold))
                        Text("+\(rest.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.12)))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("查看其余 \(rest.count) 种支持的 agent")
            }
        }
        .padding(.horizontal, 16)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Agent 分列布局

struct AgentGroup {
    let tool: String
    let sessions: [SessionData.S]
}

struct HGroup {
    let tool: String
    let items: [HistoryData.H]
}

struct AgentColumn: View {
    let tool: String
    let sessions: [SessionData.S]
    let selectedPid: Int?
    let onSelect: (Int) -> Void
    let onCopy: (SessionData.S) -> Void

    var body: some View {
        let meta = agentMeta(tool)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ToolBadge(tool: tool, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(meta.name).font(.system(size: 12, weight: .bold))
                    Text("\(sessions.count) 会话 · \(String(format: "%.0f", sessions.reduce(0) { $0 + $1.mem_mb })) MB")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 2)
            ForEach(sessions) { s in
                CompactRow(s: s, selected: selectedPid == s.pid,
                           onSelect: { onSelect(s.pid) }, onCopy: { onCopy(s) })
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(meta.color.opacity(0.22)))
    }
}

struct CompactRow: View {
    let s: SessionData.S
    let selected: Bool
    let onSelect: () -> Void
    let onCopy: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(s.label.replacingOccurrences(of: s.tool + "@", with: ""))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(String(format: "%.1f%%", s.cpu))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(s.cpu > 30 ? Color.danger : (s.cpu > 10 ? Color.warn : .primary))
                Text(String(format: "%.0fM", s.mem_mb))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(s.mem_mb > 200 ? Color.warn : .secondary)
            }
            if let d = s.digest, !d.isEmpty {
                Text(d)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary.opacity(0.8))
                    .lineLimit(1).truncationMode(.tail)
            }
            HStack(spacing: 6) {
                Text(s.tty).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.tertiary)
                Text(s.age).font(.system(size: 9.5)).foregroundStyle(.tertiary)
                if s.isIdle {
                    Text(String(format: "闲置%.0f天", s.idleDays))
                        .font(.system(size: 9.5)).foregroundStyle(Color.warn)
                }
                if s.match == "none" {
                    Text("新会话").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                }
                Spacer()
                Text("PID \(s.pid)").font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(
            selected ? Color.claude.opacity(0.12) : (hover ? Color.white.opacity(0.05) : Color.white.opacity(0.025))))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(
            selected ? Color.claude.opacity(0.4) : Color.clear))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .onTapGesture { onSelect() }
        .onTapGesture(count: 2) { onCopy() }
        .onHover { hover = $0 }
    }
}

struct HistoryColumn: View {
    let tool: String
    let items: [HistoryData.H]
    let selectedHist: String?
    let onSelect: (String) -> Void
    let onResume: (HistoryData.H) -> Void

    var body: some View {
        let meta = agentMeta(tool)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ToolBadge(tool: tool, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(meta.name).font(.system(size: 12, weight: .bold))
                    Text("最近 \(items.count) 个会话")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 2)
            ForEach(items) { h in
                HistCompactRow(h: h, selected: selectedHist == h.session_id,
                               onSelect: { onSelect(h.session_id) }, onResume: { onResume(h) })
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(meta.color.opacity(0.22)))
    }
}

struct HistCompactRow: View {
    let h: HistoryData.H
    let selected: Bool
    let onSelect: () -> Void
    let onResume: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(h.alive ? "🟢" : "⚪")
                Text(h.label.replacingOccurrences(of: h.tool + "@", with: ""))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(fmtAgo(h.last_active))
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
            if let d = h.digest, !d.isEmpty {
                Text(d)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary.opacity(0.8))
                    .lineLimit(1).truncationMode(.tail)
            }
            Text("\(h.cwd) · \(String(format: "%.1f", h.size_mb)) MB")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(
            selected ? Color.claude.opacity(0.12) : (hover ? Color.white.opacity(0.05) : Color.white.opacity(0.025))))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(
            selected ? Color.claude.opacity(0.4) : Color.clear))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .onTapGesture { onSelect() }
        .onTapGesture(count: 2) { onResume() }
        .onHover { hover = $0 }
    }
}

/// 搜索结果高亮文本:t 段灰、h 段橙加粗(Text.foregroundColor 兼容 macOS 13)
struct HighlightedText: View {
    let parts: [[String]]
    var body: some View {
        parts.reduce(Text("")) { acc, part in
            guard part.count > 1 else { return acc }
            let t = Text(part[1])
            return acc + (part[0] == "h"
                            ? t.foregroundColor(Color.claude).bold()
                            : t.foregroundColor(Color.secondary.opacity(0.85)))
        }
        .font(.system(size: 11))
        .lineLimit(1).truncationMode(.tail)
    }
}

// MARK: - 主界面

struct ContentView: View {
    @ObservedObject private var vm = HubVM.shared
    @State private var killTarget: SessionData.S?
    @State private var restoring = false
    @State private var killIdleConfirm = false
    @State private var tab = 0
    @State private var didSizeWindow = false
    @State private var renameSession: SessionData.S?
    @State private var renameHistory: HistoryData.H?
    @State private var renameText = ""
    @State private var showHelp = false
    @State private var showTrash = false
    @State private var trashTarget: HistoryData.H?
    @State private var sortOrder = 0   // 0 默认(tty) 1 CPU 2 内存 3 最近活动
    @State private var statusFilter = 0  // 0 全部 1 闲置 2 高占用

    @ViewBuilder private var runTabPage: some View {
            // 汇总卡片:会话柱状图 + CPU/内存趋势(网格与参考上限)
            HStack(spacing: 10) {
                StatCard(value: "\(vm.totals.count)", label: "活跃会话", tint: .primary,
                         bars: vm.sessions.map { ($0.mem_mb, $0.tool) })
                StatCard(value: String(format: "%.1f%%", vm.totals.cpu), label: "合计 CPU",
                         tint: Color.load(vm.totals.cpu / 400), spark: vm.cpuHist,
                         sparkMax: 100, sparkMaxLabel: "100%")
                StatCard(value: String(format: "%.0f MB", vm.totals.mem_mb), label: "合计内存",
                         tint: vm.totals.mem_mb > 1500 ? .warn : .primary, spark: vm.memHist,
                         sparkMax: vm.memSparkMax, sparkMaxLabel: "\(Int(vm.memSparkMax))M")
            }
            .padding(.horizontal, 16).padding(.bottom, 10)

            // 全量 agent 芯片:有会话的高亮,没有的灰显;右侧排序/筛选填补空区
            AgentChips(items: ALL_TOOLS.map { t in
                (t, vm.sessions.filter { $0.tool == t }.count)
            }, active: $vm.activeTool, trailing: AnyView(HStack(spacing: 6) {
                chipMenu(prefix: "排序", options: ["默认", "按 CPU", "按内存", "最近活动"], selection: $sortOrder)
                chipMenu(prefix: "筛选", options: ["全部", "闲置", "高占用"], selection: $statusFilter)
            }))
                .padding(.bottom, 10)

            // 会话列表(当前选中的 agent)
            ScrollView {
                if vm.sessions.isEmpty {
                    VStack(spacing: 8) {
                        Text("🫧").font(.system(size: 34))
                        Text("当前没有终端 AI 会话").foregroundStyle(.secondary)
                    }
                    .padding(.top, 60)
                } else if vm.sessions.filter({ $0.tool == vm.activeTool }).isEmpty {
                    VStack(spacing: 8) {
                        AgentLogo(tool: vm.activeTool, size: 40)
                        Text("\(agentMeta(vm.activeTool).name) · 暂无会话").font(.system(size: 13, weight: .semibold))
                        Text("在终端启动它后,会话会自动出现在这里").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                    .padding(.top, 50)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(runList) { s in
                            SessionRow(s: s, selected: vm.selectedPid == s.pid,
                                       onSelect: { vm.selectedPid = (vm.selectedPid == s.pid) ? nil : s.pid },
                                       onCopy: { vm.copyId(s) },
                                       onRename: {
                                           renameSession = s
                                           renameText = s.title ?? ""
                                       },
                                       onKill: { killTarget = s })
                                .contextMenu {
                                    Button {
                                        vm.pin(key: s.pinKey, on: s.pinned != true)
                                    } label: {
                                        Label(s.pinned == true ? "取消置顶" : "置顶会话",
                                              systemImage: s.pinned == true ? "pin.slash" : "pin")
                                    }
                                    Button {
                                        renameSession = s
                                        renameText = s.title ?? ""
                                    } label: {
                                        Label(s.title?.isEmpty == false ? "重命名会话" : "为会话命名",
                                              systemImage: "pencil")
                                    }
                                    Button { vm.focus(tty: s.tty) } label: {
                                        Label("跳转到该终端", systemImage: "arrow.right.circle")
                                    }
                                    Button { NSWorkspace.shared.open(URL(fileURLWithPath: s.cwd)) } label: {
                                        Label("在 Finder 打开目录", systemImage: "folder")
                                    }
                                    if !s.session_id.isEmpty {
                                        Button { vm.copyId(s) } label: {
                                            Label("复制会话 ID", systemImage: "doc.on.doc")
                                        }
                                    }
                                    Divider()
                                    Button(role: .destructive) { killTarget = s } label: {
                                        Label("结束会话(历史保留)", systemImage: "stop.circle")
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
            }
    }

    @ViewBuilder private var histTabPage: some View {
                // 全文搜索框
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                    TextField("搜索全部会话内容(最近 14 天)…", text: $vm.searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .onSubmit { vm.search(vm.searchText) }
                        .onChange(of: vm.searchText) { vm.search($0) }
                    if vm.searching {
                        ProgressView().controlSize(.small)
                    }
                    if !vm.searchText.isEmpty {
                        Button {
                            vm.searchText = ""
                            vm.search("")
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.cardBg))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.cardStroke))
                .padding(.horizontal, 16).padding(.bottom, 10)

                // 全量 agent 芯片(与运行页一致:固定在滚动区外,两端对齐)
                AgentChips(items: ALL_TOOLS.map { t in
                    (t, vm.history.filter { $0.tool == t }.count)
                }, active: $vm.activeHistTool)
                    .padding(.bottom, 10)

                ScrollView {
                    if let rs = vm.searchResults, !vm.searchText.isEmpty {
                        LazyVStack(spacing: 8) {
                            if rs.isEmpty {
                                VStack(spacing: 6) {
                                    Text("🔍").font(.system(size: 30))
                                    Text("没有匹配「\(vm.searchText)」的会话")
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.top, 50)
                            }
                            ForEach(rs) { h in
                                HistoryRow(h: h, selected: vm.selectedHist == h.session_id,
                                           onSelect: { vm.selectedHist = (vm.selectedHist == h.session_id) ? nil : h.session_id },
                                           onResume: { vm.resume(h) })
                            }
                        }
                        .padding(.horizontal, 16).padding(.bottom, 8)
                    } else if vm.history.isEmpty {
                        VStack(spacing: 8) {
                            Text("🗂").font(.system(size: 34))
                            Text("加载中或暂无历史会话").foregroundStyle(.secondary)
                        }
                        .padding(.top, 60)
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(vm.history.filter { $0.tool == vm.activeHistTool }.sorted {
                                if $0.alive != $1.alive { return !$0.alive }  // 已结束在前,运行中的沉底
                                return $0.last_active > $1.last_active
                            }) { h in
                                HistoryRow(h: h, selected: vm.selectedHist == h.session_id,
                                           onSelect: { vm.selectedHist = (vm.selectedHist == h.session_id) ? nil : h.session_id },
                                           onResume: { vm.resume(h) },
                                           onRename: {
                                               renameHistory = h
                                               renameText = h.title ?? ""
                                           },
                                           onTrash: { trashTarget = h })
                                    .contextMenu {
                                        if !h.alive {
                                            Button(role: .destructive) {
                                                trashTarget = h
                                            } label: {
                                                Label("移入回收站", systemImage: "trash")
                                            }
                                        }
                                        Button {
                                            renameHistory = h
                                            renameText = h.title ?? ""
                                        } label: {
                                            Label("重命名会话", systemImage: "pencil")
                                        }
                                        Button { vm.resume(h) } label: {
                                            Label("复活此会话", systemImage: "arrow.uturn.backward.circle")
                                        }
                                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: h.cwd)) } label: {
                                            Label("在 Finder 打开目录", systemImage: "folder")
                                        }
                                    }
                            }
                        }
                        .padding(.horizontal, 16).padding(.bottom, 8)
                    }
                }
    }

    /// 运行页列表:agent 过滤 + 状态筛选 + 排序 + 置顶优先
    private var runList: [SessionData.S] {
        var l = vm.sessions.filter { $0.tool == vm.activeTool }
        if statusFilter == 1 { l = l.filter(\.isIdle) }
        if statusFilter == 2 { l = l.filter { $0.cpu > 10 || $0.mem_mb > 200 } }
        switch sortOrder {
        case 1: l.sort { $0.cpu > $1.cpu }
        case 2: l.sort { $0.mem_mb > $1.mem_mb }
        case 3: l.sort { ($0.last_active ?? 0) > ($1.last_active ?? 0) }
        default: break  // tty 序(后端已排)
        }
        return l.filter { $0.pinned == true } + l.filter { $0.pinned != true }  // 置顶永远最前
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部:标题 + 状态
            HStack {
                HStack(spacing: 8) {
                    Circle().fill(Color.ok).frame(width: 7, height: 7)
                        .shadow(color: Color.ok.opacity(0.8), radius: 3)
                    Text("AI Session Hub")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                }
                Spacer()
                Text(vm.status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Button {
                    showHelp = true
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("功能速览")
            }
            .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 12)

            Picker("", selection: $tab) {
                Text("运行中").tag(0)
                Text("历史会话").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.bottom, 10)

            if tab == 0 {
                runTabPage
            } else {
                histTabPage
            }

            Divider().overlay(Color.cardStroke).padding(.top, 4)

            // 底部按钮
            HStack(spacing: 10) {
                if tab == 0 {
                Menu {
                    Button("新建 claude 会话(tmux)") { newSession("claude") }
                    Button("新建 codex 会话(tmux)") { newSession("codex") }
                } label: {
                    Label("新建会话", systemImage: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.08)))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.18)))
                        .contentShape(RoundedRectangle(cornerRadius: 9))
                }
                .fixedSize()
                Button { vm.refresh() } label: { Label("刷新", systemImage: "arrow.clockwise") }
                    .buttonStyle(HubButtonStyle(tint: Color(white: 0.78), filled: false))
                Spacer()
                Button { killIdleConfirm = true } label: { Label("回收闲置", systemImage: "arrow.triangle.2.circlepath") }
                    .buttonStyle(HubButtonStyle(tint: .warn, filled: false))
                    .disabled(vm.idleCount == 0)
                Button { killConfirm() } label: { Label("结束选中", systemImage: "stop.circle") }
                    .buttonStyle(HubButtonStyle(tint: .danger, filled: false))
                    .disabled(vm.selectedPid == nil)
                Button { vm.save() } label: { Label("保存快照", systemImage: "internaldrive.fill") }
                    .buttonStyle(HubButtonStyle(tint: .codex, filled: true))
                Button { restoring = true } label: { Label("一键恢复全部", systemImage: "play.fill") }
                    .buttonStyle(HubButtonStyle(tint: .claude, filled: true))
                } else {
                    Button { vm.loadHistory() } label: { Label("刷新", systemImage: "arrow.clockwise") }
                        .buttonStyle(HubButtonStyle(tint: Color(white: 0.78), filled: false))
                    Button {
                        showTrash = true
                        vm.loadTrash()
                    } label: {
                        Label(vm.trashItems.isEmpty ? "回收站" : "回收站 \(vm.trashItems.count)",
                              systemImage: "trash")
                    }
                    .buttonStyle(HubButtonStyle(tint: vm.trashItems.isEmpty ? Color(white: 0.78) : .warn, filled: false))
                    Spacer()
                    Button { resumeSelected() } label: { Label("复活选中会话", systemImage: "arrow.uturn.backward.circle.fill") }
                        .buttonStyle(HubButtonStyle(tint: .claude, filled: true))
                        .disabled(vm.selectedHist == nil)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Color.bgDeep.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .frame(minWidth: 880, minHeight: 500)
        .sheet(isPresented: $restoring) {
            RestoreSheet(vm: vm)
        }
        .alert("移入回收站?", isPresented: Binding(
            get: { trashTarget != nil }, set: { if !$0 { trashTarget = nil } })) {
            Button("移入", role: .destructive) {
                if let t = trashTarget {
                    vm.trash(tool: t.tool, cwd: t.cwd, sid: t.session_id)
                }
                trashTarget = nil
            }
            Button("取消", role: .cancel) { trashTarget = nil }
        } message: {
            Text("「\(trashTarget?.displayTitle ?? "")」将移入回收站,命名与置顶保留,可随时恢复;彻底删除需在回收站中另行操作")
        }
        .sheet(isPresented: $showTrash) {
            TrashSheet(vm: vm)
        }
        .sheet(isPresented: $showHelp) {
            VStack(alignment: .leading, spacing: 14) {
                Text("功能速览").font(.system(size: 15, weight: .bold))
                VStack(alignment: .leading, spacing: 10) {
                    helpRow("✏️ ⤴ 📁 ⛔", "会话行右侧按钮:重命名 / 跳转到 iTerm2 对应标签 / Finder 打开目录 / 结束(历史保留)")
                    helpRow("悬停摘要行", "停留半秒弹出最近对话预览(时间正序,最下为最新);鼠标可滑入弹窗阅读")
                    helpRow("单击 / 双击行", "单击选中;双击复制会话 ID")
                    helpRow("右键菜单", "完整操作:重命名 / 跳转 / Finder / 复制 ID / 结束")
                    helpRow("顶部 Agent 芯片", "按 Claude / Codex / Gemini 切换过滤")
                    helpRow("底部按钮", "保存快照(每 10 分钟也会自动保存)/ 一键恢复(可勾选)/ 回收闲置会话")
                    helpRow("菜单栏图标", "实时汇总资源;内存超 1.5GB 变 ⚠️ 提醒;关闭主窗口后退驻菜单栏")
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
                HStack {
                    Spacer()
                    Button("知道了") { showHelp = false }
                        .buttonStyle(HubButtonStyle(tint: .claude, filled: true))
                }
            }
            .padding(20)
            .frame(width: 560)
            .background(Color.bgDeep.ignoresSafeArea())
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: Binding(
            get: { renameSession != nil || renameHistory != nil },
            set: { if !$0 { renameSession = nil; renameHistory = nil } })) {
            VStack(spacing: 14) {
                Text("为会话命名").font(.system(size: 14, weight: .bold))
                TextField("标题(留空恢复默认显示)", text: $renameText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitRename() }
                Text("命名后在此处、历史页、恢复时的 iTerm 标签页中持续显示")
                    .font(.system(size: 10.5)).foregroundStyle(.tertiary)
                HStack {
                    Spacer()
                    Button("取消") { renameSession = nil; renameHistory = nil }
                        .buttonStyle(HubButtonStyle(tint: Color(white: 0.75), filled: false))
                    Button("保存") { commitRename() }
                        .buttonStyle(HubButtonStyle(tint: .claude, filled: true))
                        .keyboardShortcut(.return)
                }
            }
            .padding(20)
            .frame(width: 380)
            .background(Color.bgDeep.ignoresSafeArea())
            .preferredColorScheme(.dark)
        }
        .alert("结束这个会话?", isPresented: Binding(
            get: { killTarget != nil }, set: { if !$0 { killTarget = nil } })) {
            Button("结束", role: .destructive) {
                if let t = killTarget { vm.terminate(t) }
                killTarget = nil
            }
            Button("取消", role: .cancel) { killTarget = nil }
        } message: {
            Text(killTarget.map { "\($0.label) · PID \($0.pid)\n对话历史已落盘,之后可一键恢复拉回" } ?? "")
        }
        .alert("回收闲置会话?", isPresented: $killIdleConfirm) {
            Button("回收", role: .destructive) { vm.killIdle() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将结束 \(vm.idleCount) 个超过 24 小时没有新消息的会话,释放内存;历史已落盘,可从「历史会话」随时复活")
        }
        .onAppear {
            vm.refresh()
            // WindowGroup(id:) 的 defaultSize 不可靠;启动时按偏好比例设置窗口(959×577 整窗),
            // 延迟二次设置以覆盖 SwiftUI 布局 pass 的窗口调整
            if !didSizeWindow, let win = NSApp.windows.first(where: { $0.title.contains("AI Session Hub") }) {
                didSizeWindow = true
                let target = NSRect(x: win.frame.origin.x, y: win.frame.origin.y, width: 959, height: 577)
                win.setFrame(target, display: true, animate: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    win.setFrame(target, display: true, animate: false)
                }
            }
        }
        .onChange(of: tab) { newValue in
            if newValue == 1 { vm.loadHistory() }
        }
    }

    private func helpRow(_ key: String, _ desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(key).font(.system(size: 12, weight: .semibold))
                .frame(width: 118, alignment: .leading)
                .foregroundStyle(Color.claude.opacity(0.9))
            Text(desc).font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func commitRename() {
        let key: String
        if let s = renameSession {
            key = s.session_id.isEmpty ? "\(s.label)|\(s.cwd)" : s.session_id
        } else if let h = renameHistory {
            key = h.session_id
        } else {
            return
        }
        vm.rename(key: key, title: renameText)
        renameSession = nil
        renameHistory = nil
    }

    private func resumeSelected() {
        guard let sid = vm.selectedHist,
              let h = vm.history.first(where: { $0.session_id == sid }) else { return }
        vm.resume(h)
    }

    private func killConfirm() {
        guard let pid = vm.selectedPid,
              let s = vm.sessions.first(where: { $0.pid == pid }) else { return }
        killTarget = s
    }

    private func newSession(_ tool: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "选择新 \(tool) 会话的工作目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        vm.newInTmux(tool: tool, cwd: url.path)
    }
}

// MARK: - 会话对话预览(hover 弹层)

struct PreviewMsg: Decodable, Identifiable {
    let role: String
    let text: String
    let ts: String?
    var id: String { (ts ?? "") + role + String(text.prefix(20)) }
}

struct PreviewPopover: View {
    let msgs: [PreviewMsg]
    let label: String
    var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("最近对话").font(.system(size: 11, weight: .bold))
                Text("· \(label)").font(.system(size: 10)).foregroundStyle(.tertiary)
                    .lineLimit(1).truncationMode(.tail)
                Spacer()
                Text("时间正序 · 最下为最新").font(.system(size: 9.5)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)
            Divider().overlay(Color.white.opacity(0.08))
            if loading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在读取最近对话…").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 140)
            } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(msgs) { m in
                        HStack(alignment: .top, spacing: 7) {
                            Text(m.role == "user" ? "🙋" : "🤖")
                                .font(.system(size: 11))
                            Text(m.text)
                                .font(.system(size: 11))
                                .foregroundStyle(m.role == "user" ? Color.primary.opacity(0.9) : .secondary)
                                .lineLimit(8)
                                .textSelection(.enabled)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .frame(height: 320)  // 固定高度:popover 在窗口边缘空间不足时不再压缩裁切内容
            }
        }
        .frame(width: 500)
        .background(Color(red: 0.12, green: 0.13, blue: 0.16))
        .preferredColorScheme(.dark)
    }
}

// MARK: - 恢复勾选面板

struct RestoreEntry: Decodable, Identifiable {
    let tool: String
    let session_id: String?
    let cwd: String
    let label: String
    var id: String { (session_id?.isEmpty == false ? session_id! : "\(label)|\(cwd)") }
    var precise: Bool { tool == "claude" || tool == "codex" }
}

struct SnapshotFile: Decodable {
    let saved_at: String
    let sessions: [RestoreEntry]
}

struct RestoreSheet: View {
    @ObservedObject var vm: HubVM
    @Environment(\.dismiss) private var dismiss
    @State private var snap: SnapshotFile?
    @State private var selected: Set<String> = []

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("恢复会话").font(.system(size: 15, weight: .bold))
                Spacer()
                if let s = snap {
                    Text("快照时间 \(s.saved_at)").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
            }
            if let snap {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(snap.sessions) { e in
                            row(e)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if snap.sessions.contains(where: { !$0.precise }) {
                    Text("⚠️ 带此标注的 agent 暂不支持精确恢复:将在原目录重启为新会话(历史不接续)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.warn.opacity(0.9))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("读取快照…").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxHeight: .infinity)
            }
            Divider().overlay(Color.cardStroke)
            HStack(spacing: 10) {
                Button("全选") { selected = Set((snap?.sessions ?? []).map(\.id)) }
                    .buttonStyle(HubButtonStyle(tint: Color(white: 0.75), filled: false))
                Button("清空") { selected.removeAll() }
                    .buttonStyle(HubButtonStyle(tint: Color(white: 0.75), filled: false))
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(HubButtonStyle(tint: Color(white: 0.75), filled: false))
                Button("恢复到 tmux") { run(tmux: true) }
                    .buttonStyle(HubButtonStyle(tint: .codex, filled: true))
                    .disabled(selected.isEmpty)
                Button("恢复到 iTerm2") { run(tmux: false) }
                    .buttonStyle(HubButtonStyle(tint: .claude, filled: true))
                    .disabled(selected.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 600, height: 460)
        .background(Color.bgDeep.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
    }

    private func row(_ e: RestoreEntry) -> some View {
        let on = selected.contains(e.id)
        return HStack(spacing: 10) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(on ? Color.claude : Color(white: 0.4))
            AgentLogo(tool: e.tool, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.label).font(.system(size: 12, weight: .semibold))
                Text(e.cwd).font(.system(size: 10)).foregroundStyle(.tertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if !e.precise {
                Text("⚠️ 原目录重启").font(.system(size: 10)).foregroundStyle(Color.warn)
                    .help("该 agent 暂不支持精确恢复:将在原目录重启为新会话,历史不接续")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.claude.opacity(0.08) : Color.white.opacity(0.03)))
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .onTapGesture { toggle(e.id) }
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    private func load() {
        let path = NSHomeDirectory() + "/ai-session-manager/snapshots/latest.json"
        guard let data = FileManager.default.contents(atPath: path),
              let parsed = try? JSONDecoder().decode(SnapshotFile.self, from: data) else {
            vm.status = "❌ 没有可用的快照,先保存一次"
            dismiss()
            return
        }
        snap = parsed
        let last = UserDefaults.standard.stringArray(forKey: "lastRestoreSelection") ?? []
        selected = last.isEmpty ? Set(parsed.sessions.map(\.id)) : Set(last).intersection(Set(parsed.sessions.map(\.id)))
        if selected.isEmpty { selected = Set(parsed.sessions.map(\.id)) }
    }

    private func run(tmux: Bool) {
        UserDefaults.standard.set(Array(selected), forKey: "lastRestoreSelection")
        vm.restore(useTmux: tmux, only: Array(selected))
        dismiss()
    }
}

// MARK: - 回收站面板

struct TrashSheet: View {
    @ObservedObject var vm: HubVM
    @Environment(\.dismiss) private var dismiss
    @State private var purgeTarget: TrashItem?
    @State private var confirmEmpty = false

    private func displayName(_ item: TrashItem) -> String {
        if let t = item.title, !t.isEmpty { return t }
        return String(item.sid.prefix(16)) + "…"
    }

    private var purgeName: String {
        guard let t = purgeTarget else { return "" }
        if let title = t.title, !title.isEmpty { return title }
        return String(t.sid.prefix(12))
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("回收站").font(.system(size: 15, weight: .bold))
                Text("· \(vm.trashItems.count) 项").font(.system(size: 11)).foregroundStyle(.tertiary)
                Spacer()
                Button {
                    confirmEmpty = true
                } label: {
                    Label("清空", systemImage: "trash")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(HubButtonStyle(tint: .danger, filled: false))
                .disabled(vm.trashItems.isEmpty)
            }
            if vm.trashItems.isEmpty {
                VStack(spacing: 8) {
                    Text("🗑").font(.system(size: 32))
                    Text("回收站是空的").foregroundStyle(.secondary)
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(vm.trashItems) { item in
                            HStack(spacing: 10) {
                                AgentLogo(tool: item.tool, size: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(displayName(item))
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                    Text("删除于 \(item.deleted_at) · \(String(format: "%.1f", item.size_mb)) MB")
                                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                                    if let cwd = item.cwd, !cwd.isEmpty {
                                        Text(cwd).font(.system(size: 9.5)).foregroundStyle(.tertiary)
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                }
                                Spacer()
                                Button {
                                    vm.trashRestore(item.sid)
                                } label: {
                                    Label("恢复", systemImage: "arrow.uturn.backward")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(HubButtonStyle(tint: .ok, filled: false))
                                Button {
                                    purgeTarget = item
                                } label: {
                                    Image(systemName: "xmark.bin")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.danger.opacity(0.85))
                                .help("彻底删除(不可恢复)")
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.03)))
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            Divider().overlay(Color.cardStroke)
            HStack {
                Text("恢复时会话回到原路径,命名与置顶自动生效").font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(HubButtonStyle(tint: Color(white: 0.75), filled: false))
            }
        }
        .padding(18)
        .frame(width: 620, height: 460)
        .background(Color.bgDeep.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .alert("彻底删除这个会话?", isPresented: Binding(
            get: { purgeTarget != nil }, set: { if !$0 { purgeTarget = nil } })) {
            Button("彻底删除", role: .destructive) {
                if let t = purgeTarget { vm.trashPurge(t.sid) }
                purgeTarget = nil
            }
            Button("取消", role: .cancel) { purgeTarget = nil }
        } message: {
            Text("「\(purgeName)」将被永久删除,命名与置顶一并清理,无法恢复")
        }
        .alert("清空回收站?", isPresented: $confirmEmpty) {
            Button("清空", role: .destructive) { vm.trashEmpty() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将永久删除回收站中全部 \(vm.trashItems.count) 个会话,无法恢复")
        }
    }
}

// MARK: - 启动

@main
struct HubApp: App {
    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
        }
        .defaultSize(width: 959, height: 551)
        MenuBarExtra {
            MenuBarContent()
        } label: {
            MenuBarLabel()
        }
    }
}

struct MenuBarLabel: View {
    @ObservedObject private var vm = HubVM.shared

    /// 菜单栏用模板图标(纯星芒单形,系统自动适配深浅菜单栏与 hover 高亮)
    private static let logo: NSImage? = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("icons/menubar.svg"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.isTemplate = true
        return img
    }()

    var body: some View {
        if let logo = Self.logo {
            if vm.totals.mem_mb > 1500 {
                HStack(spacing: 2) {
                    Image(nsImage: logo).resizable().frame(width: 15, height: 15)
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.warn)
                }
            } else {
                Image(nsImage: logo).resizable().frame(width: 16, height: 16)
            }
        } else {
            Image(systemName: vm.totals.mem_mb > 1500 ? "exclamationmark.triangle.fill" : "sparkles.rectangle.stack")
        }
    }
}

struct MenuBarContent: View {
    @ObservedObject private var vm = HubVM.shared
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text("🤖 \(vm.totals.count) 会话 · CPU \(String(format: "%.1f", vm.totals.cpu))% · 内存 \(String(format: "%.0f", vm.totals.mem_mb)) MB")
        if vm.totals.mem_mb > 1500 {
            Text("⚠️ AI 会话内存超水位,建议回收闲置")
        }
        Divider()
        Button("打开主窗口") {
            NSApp.setActivationPolicy(.regular)  // 从菜单栏模式唤回,恢复 Dock 图标
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("保存快照") { vm.save() }
        Button("回收闲置会话") { vm.killIdle() }
        Divider()
        Button("退出") { NSApp.terminate(nil) }
    }
}
