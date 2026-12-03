#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
AI Session Hub Backend — Manages claude / codex sessions in the terminal
Commands:
  list                  Output running sessions + resource usage as JSON
  save                  Save a snapshot of all sessions to snapshots/
  restore [path]        Open iTerm2 tabs and resume all sessions from the snapshot (default latest)
  kill <pid>            Terminate a specified session process
Principle: conversation history is already persisted to disk in ~/.claude/projects and ~/.codex/sessions;
this tool only needs to record (tool, session_id, cwd) to bring everything back after a restart.
"""
import glob
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time

HOME = os.path.expanduser("~")
CLAUDE_DIR = os.path.join(HOME, ".claude", "projects")
CODEX_DIR = os.path.join(HOME, ".codex", "sessions")
BASE_DIR = os.path.join(HOME, "ai-session-manager")
SNAP_DIR = os.path.join(BASE_DIR, "snapshots")
LATEST = os.path.join(SNAP_DIR, "latest.json")
UUID_RE = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")

# 用户置顶的会话(session_id → 1),重启/恢复后依然保留
PINNED_FILE = os.path.join(BASE_DIR, "pinned.json")


def load_pinned():
    try:
        with open(PINNED_FILE) as f:
            p = json.load(f)
        if isinstance(p, dict):
            return p
    except (OSError, ValueError):
        pass
    return {}


def save_pinned(p):
    try:
        with open(PINNED_FILE, "w") as f:
            json.dump(p, f, ensure_ascii=False, indent=1)
    except OSError:
        pass


# 用户手动命名的会话标题(session_id → title),重启/恢复后依然保留
TITLES_FILE = os.path.join(BASE_DIR, "titles.json")


def load_titles():
    try:
        with open(TITLES_FILE) as f:
            t = json.load(f)
        if isinstance(t, dict):
            return t
    except (OSError, ValueError):
        pass
    return {}


def save_titles(t):
    try:
        with open(TITLES_FILE, "w") as f:
            json.dump(t, f, ensure_ascii=False, indent=1)
    except OSError:
        pass


# 跨调用持久缓存(mtime 命中则跳过文件读取),把稳态刷新的 IO 降到最低
CACHE_FILE = "/tmp/ai_session_hub_cache.json"


def load_cache():
    try:
        with open(CACHE_FILE) as f:
            c = json.load(f)
        if isinstance(c, dict) and isinstance(c.get("digest"), dict):
            return c
    except (OSError, ValueError):
        pass
    return {"digest": {}}


def save_cache(c):
    try:
        with open(CACHE_FILE, "w") as f:
            json.dump(c, f)
    except OSError:
        pass

# Agent 注册表:tier 1 = 会话级深度支持(id 匹配/摘要/精确恢复)
#              tier 2 = 进程识别 + cwd 快照恢复(装了就自动出现在面板)
AGENTS = {
    "claude":       dict(name="Claude Code", tier=1),
    "codex":        dict(name="Codex CLI", tier=1),
    "gemini":       dict(name="Gemini CLI", tier=2),
    "opencode":     dict(name="OpenCode", tier=2),
    "amp":          dict(name="Amp", tier=2),
    "cursor-agent": dict(name="Cursor Agent", tier=2),
    "copilot":      dict(name="Copilot CLI", tier=2),
    "qwen":         dict(name="Qwen Code", tier=2),
    "aider":        dict(name="Aider", tier=2),
    "crush":        dict(name="Crush", tier=2),
    "goose":        dict(name="Goose", tier=2),
}


def sh(cmd, timeout=15, env=None):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, env=env)
        return r.stdout.strip()
    except Exception:
        return ""


def agent_of(cmd):
    """从命令行识别 agent:直接二进制 或 解释器包装(node/python 脚本等)"""
    parts = cmd.split()
    if not parts:
        return None
    exe = os.path.basename(parts[0])
    if exe in AGENTS:
        return exe
    if exe in ("node", "python3", "python", "deno", "bun") and len(parts) > 1:
        for p in parts[1:3]:
            b = os.path.basename(p)
            if b in AGENTS:
                return b
    return None


def ps_sessions():
    out = sh(["ps", "-axo", "pid=,tty=,%cpu=,rss=,etime=,command="])
    res = []
    for line in out.splitlines():
        parts = line.split(None, 5)
        if len(parts) < 6:
            continue
        pid, tty, cpu, rss, etime, cmd = parts
        if tty.strip() == "??":  # Exclude background daemon processes (e.g. Digital Twin Worker)
            continue
        exe = agent_of(cmd)
        if exe:
            res.append(dict(pid=int(pid), tty=tty, cpu=float(cpu),
                            rss_mb=round(int(rss) / 1024, 1),
                            etime=etime, tool=exe, cmd=cmd))
    return res


def cwd_of(pid):
    for l in sh(["lsof", "-a", "-p", str(pid), "-d", "cwd", "-Fn"]).splitlines():
        if l.startswith("n/"):
            return l[1:]
    return HOME


def etime_to_secs(e):
    days = 0
    if "-" in e:
        d, e = e.split("-", 1)
        days = int(d)
    p = [int(x) for x in e.split(":")]
    while len(p) < 3:
        p.insert(0, 0)
    return days * 86400 + p[0] * 3600 + p[1] * 60 + p[2]


def fmt_age(e):
    t = etime_to_secs(e)
    if t >= 86400:
        return f"{t // 86400}d{(t % 86400) // 3600}h"
    if t >= 3600:
        return f"{t // 3600}h{(t % 3600) // 60}m"
    return f"{t // 60}m"


def munge(path):
    return path.replace("/", "-")


def extract_text(obj):
    if not isinstance(obj, dict):
        return "", ""
    msg = obj.get("message")
    if not isinstance(msg, dict):
        payload = obj.get("payload")  # codex rollout: {"type":"response_item","payload":{...}}
        if isinstance(payload, dict) and payload.get("type") == "message":
            msg = payload
        else:
            return "", ""
    role = obj.get("type") or msg.get("role") or ""
    c = msg.get("content")
    text = ""
    if isinstance(c, str):
        text = c
    elif isinstance(c, list):
        text = " ".join(p.get("text", "") for p in c
                        if isinstance(p, dict) and p.get("type") in ("text", "output_text", "input_text"))
    return role, text.strip()


def last_message(tool, cwd, sid, cache=None, path=None):
    """读取会话文件尾部取摘要;mtime 缓存命中则零 IO;返回 (digest, mtime)

    path: 已知文件路径时直传,避免含空格目录(如 Application Support)的还原歧义。"""
    if not sid:
        return "", 0
    if path:
        f = path
    elif tool == "claude":
        f = os.path.join(CLAUDE_DIR, munge(cwd), sid + ".jsonl")
    else:
        hits = glob.glob(os.path.join(CODEX_DIR, "**", f"rollout-*-{sid}.jsonl"), recursive=True)
        if not hits:
            return "", 0
        f = hits[0]
    try:
        mtime = os.stat(f).st_mtime
        size = os.path.getsize(f)
    except OSError:
        return "", 0
    key = f"{tool}:{sid}"
    if cache is not None:
        hit = cache.get(key)
        if hit and abs(hit[0] - mtime) < 1:  # 会话无新消息 → 直接用缓存摘要
            return hit[1], mtime
    try:
        with open(f, "rb") as fh:
            fh.seek(max(0, size - 24576))  # 24KB 尾部足够覆盖最近几条消息
            lines = fh.read().decode("utf-8", "ignore").splitlines()
    except OSError:
        return "", 0
    for line in reversed(lines):
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            obj = json.loads(line)
        except ValueError:
            continue
        role, text = extract_text(obj)
        if text:
            tag = "🙋" if role == "user" else "🤖"
            digest = f"{tag} {text[:100]}".replace("\n", " ")
            if cache is not None:
                cache[key] = (mtime, digest)
            return digest, mtime
    return "", mtime


def unmunge(m):
    """目录名还原成路径:'-' 可能来自 '/' 也可能是目录名自带的,回溯 + isdir 校验"""
    segs = [s for s in m.split("-") if s]

    def bt(i, path):
        if i == len(segs):
            return path if os.path.isdir(path) else None
        nxt = (path + "/" + segs[i]) if path else "/" + segs[i]
        r = bt(i + 1, nxt)
        if r:
            return r
        if path:
            r2 = bt(i + 1, path + "-" + segs[i])
            if r2:
                return r2
        return None

    return bt(0, "") or ("/" + m.strip("-").replace("-", "/"))


def first_line_cwd(path):
    """会话文件头部若干行里通常带 cwd 元数据(在第一条 message 行)"""
    try:
        with open(path, "rb") as fh:
            head = fh.read(65536).decode("utf-8", "ignore").splitlines()
        for line in head[:30]:
            line = line.strip()
            if '"cwd"' not in line and '"workdir"' not in line:
                continue
            obj = json.loads(line)
            cwd = obj.get("cwd") or obj.get("workdir")
            if cwd and os.path.isdir(cwd):
                return cwd
    except (OSError, ValueError):
        pass
    return None


def claude_session(cwd, started, cmd):
    m = re.search(r"--resume\s+([0-9a-f-]{36})", cmd)
    if m:
        return m.group(1), "argv"
    d = os.path.join(CLAUDE_DIR, munge(cwd))
    cands = []
    for f in glob.glob(os.path.join(d, "*.jsonl")):
        try:
            st = os.stat(f)
        except OSError:
            continue
        cands.append((st.st_birthtime, st.st_mtime, os.path.basename(f)[:-6]))
    if not cands:
        return "", "none"
    born = [c for c in cands if c[0] >= started - 120]
    if born:  # Session file created right after process started ⇒ belonging to this process
        best = min(born, key=lambda c: c[0] - started)
        return best[2], "birth"
    best = max(cands, key=lambda c: c[1])  # Fallback: session switched via /resume inside TUI
    return best[2], "mtime"


def codex_session(started):
    cands = []
    for f in glob.glob(os.path.join(CODEX_DIR, "**", "rollout-*.jsonl"), recursive=True):
        try:
            st = os.stat(f)
        except OSError:
            continue
        m = UUID_RE.search(os.path.basename(f))
        if m:
            cands.append((st.st_birthtime, st.st_mtime, m.group(0)))
    if not cands:
        return "", "none"
    born = [c for c in cands if c[0] >= started - 120]
    if born:
        best = min(born, key=lambda c: c[0] - started)
        return best[2], "birth"
    return max(cands, key=lambda c: c[1])[2], "mtime"


def cwds_of(pids):
    """一次 lsof 批量取所有进程的 cwd(替代逐进程 fork,11 次 → 1 次)"""
    if not pids:
        return {}
    out = sh(["lsof", "-a", "-p", ",".join(str(p) for p in pids), "-d", "cwd", "-Fn"])
    res, cur = {}, None
    for line in out.splitlines():
        if line.startswith("p") and line[1:].isdigit():
            cur = int(line[1:])
        elif line.startswith("n/") and cur is not None:
            res[cur] = line[1:]
            cur = None
    return res


def discover():
    now = time.time()
    procs = ps_sessions()
    cwd_map = cwds_of([p["pid"] for p in procs])
    cache = load_cache()
    dcache = cache["digest"]
    titles = load_titles()
    pinned = load_pinned()
    sessions = []
    for p in procs:
        p["cwd"] = cwd_map.get(p["pid"]) or HOME
        started = now - etime_to_secs(p["etime"])
        if p["tool"] == "claude":
            sid, how = claude_session(p["cwd"], started, p["cmd"])
        elif p["tool"] == "codex":
            sid, how = codex_session(started)
        else:  # tier 2 agent:识别进程与 cwd,不做会话级匹配
            sid, how = "", "na"
        base = os.path.basename(p["cwd"].rstrip("/")) or "home"
        digest, last_active = last_message(p["tool"], p["cwd"], sid, dcache) if sid else ("", 0)
        manual_title = titles.get(sid) if sid else None  # 手动命名 > 目录名
        pkey = sid or f"{p['tool']}@{base}|{p['cwd']}"  # 与恢复/命名一致的键(tier2 无 sid)
        sessions.append(dict(pid=p["pid"], tty=p["tty"], cpu=p["cpu"], mem_mb=p["rss_mb"],
                             age=fmt_age(p["etime"]), tool=p["tool"],
                             tool_name=AGENTS.get(p["tool"], {}).get("name", p["tool"]),
                             session_id=sid, match=how, cwd=p["cwd"],
                             label=f"{p['tool']}@{base}",
                             title=manual_title or "",
                             title_source="manual" if manual_title else "",
                             pinned=bool(pinned.get(pkey)),
                             digest=digest, last_active=int(last_active)))
    sessions.sort(key=lambda x: x["tty"])
    # 同一 session_id 去重:存在「原进程 + --resume 副本」并存的窗口期,保留占用更大的进程
    dedup = {}
    for s in sessions:
        key = s["session_id"] or f"pid:{s['pid']}"
        if key not in dedup or s["mem_mb"] > dedup[key]["mem_mb"]:
            dedup[key] = s
    sessions = sorted(dedup.values(), key=lambda x: x["tty"])
    cache["alive_ids"] = sorted(s["session_id"] for s in sessions if s["session_id"])
    save_cache(cache)
    return sessions


def cmd_list():
    s = discover()
    totals = dict(count=len(s), cpu=round(sum(x["cpu"] for x in s), 1),
                  mem_mb=round(sum(x["mem_mb"] for x in s)))
    print(json.dumps(dict(sessions=s, totals=totals), ensure_ascii=False))


def cmd_save(auto=False):
    os.makedirs(SNAP_DIR, exist_ok=True)
    s = discover()
    data = dict(saved_at=time.strftime("%Y-%m-%d %H:%M:%S"), sessions=s)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    if auto:
        path = os.path.join(SNAP_DIR, f"auto-{stamp}.json")
        autos = sorted(glob.glob(os.path.join(SNAP_DIR, "auto-*.json")))
        for old in autos[:-3]:  # 滚动保留最近 3 份自动快照
            try:
                os.remove(old)
            except OSError:
                pass
    else:
        path = os.path.join(SNAP_DIR, f"snapshot-{stamp}.json")
    with open(path, "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
    with open(LATEST, "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
    if not auto:
        print(path)


def as_escape(s):
    return s.replace("\\", "\\\\").replace('"', '\\"')


def build_cmds(entries):
    """快照条目 → [(label, cwd, cmd)];缺失 session 文件的记入 skipped"""
    items, skipped = [], []
    for s in entries:
        sid, cwd, tool, label = s["session_id"], s["cwd"], s["tool"], s["label"]
        if sid and tool == "claude":
            f = os.path.join(CLAUDE_DIR, munge(cwd), sid + ".jsonl")
            if not os.path.exists(f):
                skipped.append(f"{label}: session 文件缺失 {sid[:8]}")
                continue
            cmd = f"claude --resume {sid}"
        elif sid and tool == "codex":
            cmd = f"codex resume {sid}"
        else:
            cmd = tool
        tab_name = s.get("title") or label  # iTerm2 tab 名优先用用户命名
        items.append((tab_name, cwd, cmd))
    return items, skipped


def iterm_open_tabs(items):
    """在 iTerm2 新窗口按顺序开 tab 执行命令"""
    as_parts = ['tell application "iTerm2"\n  activate\n  set w to create window with default profile\n  tell w']
    for i, (label, cwd, cmd) in enumerate(items):
        safe_cwd = "'" + cwd.replace("'", "'\\''") + "'"  # 单引号包裹,内部单引号转义
        shell_cmd = f"cd {safe_cwd} && {cmd}"
        body = f'      write text "{as_escape(shell_cmd)}"'
        head = f'      set name to "{as_escape(label)}"'
        if i == 0:
            as_parts.append(f"    tell current session of current tab\n{head}\n{body}\n    end tell")
        else:
            as_parts.append(f"    set t to create tab with default profile\n"
                            f"    tell current session of t\n{head}\n{body}\n    end tell")
    as_parts.append("  end tell\nend tell")
    out = sh(["osascript", "-e", "\n".join(as_parts)], timeout=60)
    if out:
        print(f"[osascript] {out}")


def tmux_available():
    return shutil.which("tmux") is not None


def cmd_restore(path=None, use_tmux=False, only=None):
    path = path or LATEST
    if not os.path.exists(path):
        print(f"[!] 快照不存在: {path}")
        sys.exit(1)
    with open(path) as f:
        data = json.load(f)
    entries = data["sessions"]
    if only is not None:  # 勾选恢复:按 session_id(无 id 的 tier2 条目按 label|cwd)过滤
        def key_of(e):
            return e["session_id"] or f"{e['label']}|{e['cwd']}"
        entries = [e for e in entries if key_of(e) in only]
    items, skipped = build_cmds(entries)
    if not items:
        print("[!] 没有可恢复的会话")
        sys.exit(1)
    if use_tmux:
        if not tmux_available():
            print("[!] 未安装 tmux,先执行: brew install tmux;或改用 iTerm2 模式恢复")
            sys.exit(1)
        sh(["tmux", "kill-session", "-t", "aihub"])
        for i, (label, cwd, cmd) in enumerate(items):
            if i == 0:
                sh(["tmux", "new-session", "-d", "-s", "aihub", "-n", label, "-c", cwd, cmd])
            else:
                sh(["tmux", "new-window", "-t", "aihub", "-n", label, "-c", cwd, cmd])
        iterm_open_tabs([("tmux", os.path.expanduser("~"), "tmux attach-session -t aihub")])
        print(f"[✓] 已在 tmux 会话 aihub 恢复 {len(items)} 个窗口(已在 iTerm2 attach)")
    else:
        iterm_open_tabs(items)
        print(f"[✓] 已在 iTerm2 恢复 {len(items)} 个会话(来自 {os.path.basename(path)})")
    for s in skipped:
        print(f"[跳过] {s}")


def cmd_new(tool, cwd):
    """在 tmux 会话 aihub 里新建一个 claude/codex 会话,并在 iTerm2 attach"""
    if not tmux_available():
        print("[!] 未安装 tmux,先执行: brew install tmux")
        sys.exit(1)
    has = subprocess.run(["tmux", "has-session", "-t", "aihub"], capture_output=True)
    if has.returncode != 0:
        sh(["tmux", "new-session", "-d", "-s", "aihub", "-c", cwd, tool])
    else:
        sh(["tmux", "new-window", "-t", "aihub", "-c", cwd, tool])
    iterm_open_tabs([("tmux", os.path.expanduser("~"), "tmux attach-session -t aihub")])
    print(f"[✓] 已新建 {tool} 会话({cwd})并 attach")


def cmd_pin(key, on):
    """置顶/取消置顶(按 session_id 持久化)"""
    p = load_pinned()
    if on:
        p[key] = 1
        print(f"[✓] 已置顶 {key[:16]}")
    else:
        p.pop(key, None)
        print(f"[✓] 已取消置顶 {key[:16]}")
    save_pinned(p)


# ============ 回收站:删除的历史会话先移入,可恢复/彻底删除 ============

TRASH_DIR = os.path.join(BASE_DIR, "trash")


def session_paths(tool, cwd, sid):
    """返回 (原目录, [会话文件及附属目录])"""
    if tool == "claude":
        d = os.path.join(CLAUDE_DIR, munge(cwd))
        paths = []
        f = os.path.join(d, sid + ".jsonl")
        if os.path.exists(f):
            paths.append(f)
        sub = os.path.join(d, sid)  # checkpoints 等附属目录
        if os.path.isdir(sub):
            paths.append(sub)
        return d, paths
    hits = [h for h in glob.glob(os.path.join(CODEX_DIR, "**", f"rollout-*-{sid}.jsonl"),
                                 recursive=True) if os.path.exists(h)]
    return (os.path.dirname(hits[0]) if hits else ""), hits


def cmd_trash(tool, cwd, sid):
    """移入回收站(保留原路径元数据与命名/置顶,恢复时原样回来)"""
    orig_dir, paths = session_paths(tool, cwd, sid)
    if not paths:
        print("[!] 找不到会话文件")
        sys.exit(1)
    dest = os.path.join(TRASH_DIR, sid)
    os.makedirs(dest, exist_ok=True)
    meta = dict(tool=tool, cwd=cwd, sid=sid,
                title=load_titles().get(sid, ""),
                deleted_at=time.strftime("%Y-%m-%d %H:%M:%S"),
                orig_dir=orig_dir,
                files=[os.path.basename(p) for p in paths])
    with open(os.path.join(dest, "meta.json"), "w") as f:
        json.dump(meta, f, ensure_ascii=False)
    for p in paths:
        try:
            os.rename(p, os.path.join(dest, os.path.basename(p)))
        except OSError:
            pass
    print(f"[✓] 已移入回收站: {meta['title'] or sid[:12]}")


def _trash_dir_size(d):
    total = 0
    for root, _, files in os.walk(d):
        for f in files:
            try:
                total += os.path.getsize(os.path.join(root, f))
            except OSError:
                pass
    return total


def cmd_trash_list():
    items = []
    if os.path.isdir(TRASH_DIR):
        for sid in os.listdir(TRASH_DIR):
            mp = os.path.join(TRASH_DIR, sid, "meta.json")
            if not os.path.exists(mp):
                continue
            try:
                m = json.load(open(mp))
            except (OSError, ValueError):
                continue
            m["size_mb"] = round(_trash_dir_size(os.path.join(TRASH_DIR, sid)) / 1048576, 1)
            items.append(m)
    items.sort(key=lambda x: x.get("deleted_at", ""), reverse=True)
    print(json.dumps(dict(sessions=items), ensure_ascii=False))


def cmd_trash_restore(sid):
    """从回收站恢复到原路径(命名/置顶本就保留,直接生效)"""
    d = os.path.join(TRASH_DIR, sid)
    mp = os.path.join(d, "meta.json")
    if not os.path.exists(mp):
        print("[!] 回收站里没有这个会话")
        sys.exit(1)
    m = json.load(open(mp))
    if m.get("orig_dir"):
        os.makedirs(m["orig_dir"], exist_ok=True)
    for f in m.get("files", []):
        src = os.path.join(d, f)
        if os.path.exists(src):
            os.rename(src, os.path.join(m["orig_dir"], f))
    try:
        os.remove(mp)
        os.rmdir(d)
    except OSError:
        pass
    print(f"[✓] 已恢复: {m.get('title') or sid[:12]}")


def cmd_trash_purge(sid):
    """彻底删除(同时清理该会话的命名与置顶)"""
    shutil.rmtree(os.path.join(TRASH_DIR, sid), ignore_errors=True)
    for loader, saver, name in [(load_titles, save_titles, "titles"), (load_pinned, save_pinned, "pinned")]:
        data = loader()
        if data.pop(sid, None) is not None:
            saver(data)
    print(f"[✓] 已彻底删除 {sid[:12]}")


def cmd_trash_empty():
    if not os.path.isdir(TRASH_DIR):
        print("[✓] 回收站已空")
        return
    n = 0
    for sid in os.listdir(TRASH_DIR):
        shutil.rmtree(os.path.join(TRASH_DIR, sid), ignore_errors=True)
        n += 1
        for loader, saver in [(load_titles, save_titles), (load_pinned, save_pinned)]:
            data = loader()
            if data.pop(sid, None) is not None:
                saver(data)
    print(f"[✓] 已清空回收站({n} 项)")


def cmd_rename(key, title):
    """设置/清除会话标题(留空清除,回退目录名)"""
    t = load_titles()
    if title.strip():
        t[key] = title.strip()[:60]
        print(f"[✓] 已命名: {title.strip()[:60]}")
    else:
        t.pop(key, None)
        print("[✓] 已清除命名")
    save_titles(t)


def cmd_preview(tool, cwd, sid, limit=10):
    """hover 预览:会话尾部最近的用户/AI 对话片段"""
    if tool == "claude":
        f = os.path.join(CLAUDE_DIR, munge(cwd), sid + ".jsonl")
        if not os.path.exists(f):
            print("[]")
            return
    else:
        hits = glob.glob(os.path.join(CODEX_DIR, "**", f"rollout-*-{sid}.jsonl"), recursive=True)
        if not hits:
            print("[]")
            return
        f = hits[0]
    try:
        size = os.path.getsize(f)
        with open(f, "rb") as fh:
            fh.seek(max(0, size - 1048576))  # 尾部 1MB:容纳超长消息挤占后仍有完整多轮
            lines = fh.read().decode("utf-8", "ignore").splitlines()
    except OSError:
        print("[]")
        return
    msgs = []
    for line in lines:
        line = line.strip()
        if not line.startswith("{") or '"type"' not in line:
            continue
        try:
            obj = json.loads(line)
        except ValueError:
            continue
        if obj.get("isSidechain"):  # 子 agent 对话不混入
            continue
        role, text = extract_text(obj)
        if not text or role not in ("user", "assistant"):
            continue
        ts = obj.get("timestamp") or ""
        msgs.append(dict(role=role, text=text[:400], ts=ts))
    print(json.dumps(msgs[-limit:], ensure_ascii=False))


def cmd_focus(tty):
    """在 iTerm2 中定位并激活指定 tty 对应的会话 tab"""
    script = f'''
tell application "iTerm2"
    activate
    repeat with w in windows
        repeat with t in tabs of w
            repeat with s in sessions of t
                if tty of s is "/dev/{tty}" then
                    select w
                    select t
                    return
                end if
            end repeat
        end repeat
    end repeat
end tell'''
    out = sh(["osascript", "-e", script], timeout=15)
    if out:
        print(f"[osascript] {out}")
    print(f"[✓] 已定位 {tty}")


def cmd_kill(pid):
    pid = int(pid)
    try:
        os.kill(pid, signal.SIGTERM)
        print(f"[✓] Sent SIGTERM to {pid}")
    except ProcessLookupError:
        print(f"[!] Process no longer exists: {pid}")
    except PermissionError:
        print(f"[!] No permission: {pid}")


IDLE_SECS = 86400  # 超过 24h 没有新消息视为闲置


def cmd_kill_idle(dry=False):
    """回收闲置会话:进程活着但超过 24h 没有新对话;历史已落盘,杀了不丢"""
    now = time.time()
    killed = []
    for s in discover():
        la = s.get("last_active") or 0
        if la and now - la > IDLE_SECS:
            killed.append(s)
    if dry:
        for s in killed:
            print(f"[dry] {s['label']} 闲置 {(now - s['last_active']) / 86400:.1f} 天 (PID {s['pid']})")
        print(f"[dry] 共 {len(killed)} 个闲置会话待回收")
        return
    if not killed:
        print("[✓] 没有闲置会话")
        return
    for s in killed:
        try:
            os.kill(s["pid"], signal.SIGTERM)
            print(f"[✓] 已回收 {s['label']} (PID {s['pid']})")
        except (ProcessLookupError, PermissionError):
            pass
    print(f"[✓] 共回收 {len(killed)} 个闲置会话")


AUTO_EXCLUDE = ("TwinWorker",)  # 自动化工作区(数字分身等)不算用户会话,不进历史/搜索


def cmd_history(limit=40):
    """列出最近的历史会话(含已结束的),供启动器复活"""
    items = []
    cache = load_cache()
    dcache = cache["digest"]
    alive_ids = {s["session_id"]: s for s in discover()}
    for d in (os.listdir(CLAUDE_DIR) if os.path.isdir(CLAUDE_DIR) else []):
        if any(x in d for x in AUTO_EXCLUDE):
            continue
        full = os.path.join(CLAUDE_DIR, d)
        if not os.path.isdir(full):
            continue
        for f in glob.glob(os.path.join(full, "*.jsonl")):
            sid = os.path.basename(f)[:-6]
            try:
                st = os.stat(f)
            except OSError:
                continue
            items.append(dict(tool="claude", sid=sid, path=f, mtime=st.st_mtime,
                              size=st.st_size, munged=d))
    for f in glob.glob(os.path.join(CODEX_DIR, "**", "rollout-*.jsonl"), recursive=True):
        m = UUID_RE.search(os.path.basename(f))
        if not m:
            continue
        try:
            st = os.stat(f)
        except OSError:
            continue
        items.append(dict(tool="codex", sid=m.group(0), path=f, mtime=st.st_mtime,
                          size=st.st_size, munged=None))
    items.sort(key=lambda x: -x["mtime"])
    out = []
    for it in items[:limit]:
        cwd = first_line_cwd(it["path"]) or (unmunge(it["munged"]) if it["munged"] else HOME)
        digest, _ = last_message(it["tool"], cwd, it["sid"], dcache, path=it["path"])
        manual_title = load_titles().get(it["sid"])
        out.append(dict(session_id=it["sid"], tool=it["tool"], cwd=cwd, digest=digest,
                        last_active=int(it["mtime"]), size_mb=round(it["size"] / 1048576, 1),
                        alive=it["sid"] in alive_ids,
                        label=f"{it['tool']}@{os.path.basename(cwd.rstrip('/')) or 'home'}",
                        title=manual_title or "",
                        title_source="manual" if manual_title else ""))
    print(json.dumps(dict(sessions=out), ensure_ascii=False))


def cmd_resume(tool, cwd, sid):
    """在 iTerm2 新 tab 复活一个历史会话"""
    if tool == "claude":
        f = os.path.join(CLAUDE_DIR, munge(cwd), sid + ".jsonl")
        if not os.path.exists(f):
            print(f"[!] 会话文件不在 {cwd} 下,无法恢复 {sid[:8]}")
            sys.exit(1)
        cmd = f"claude --resume {sid}"
    else:
        cmd = f"codex resume {sid}"
    iterm_open_tabs([(f"{tool}@{os.path.basename(cwd.rstrip('/')) or 'home'}", cwd, cmd)])
    print(f"[✓] 已在 iTerm2 打开会话 {sid[:8]}")


def cmd_search(query, days=14):
    """全文搜索会话内容:默认最近 N 天;字节加权并行 + cwd 缓存 + 同词结果缓存"""
    q = query.strip()
    if not q:
        print(json.dumps(dict(sessions=[]), ensure_ascii=False))
        return
    t0 = time.time()
    cache = load_cache()

    # 同词 60s 结果缓存(防抖重复触发 / 反复搜同词 → 零成本秒回)
    sc = cache.get("search") or {}
    hit = sc.get(f"{q}|{days}")
    if hit and time.time() - hit[0] < 60:
        print(json.dumps(hit[1], ensure_ascii=False))
        return

    cutoff = time.time() - days * 86400

    # 待搜文件清单(时间范围内),一次 stat 同时拿 mtime 和 size
    targets = []
    if os.path.isdir(CLAUDE_DIR):
        for f in glob.glob(os.path.join(CLAUDE_DIR, "*", "*.jsonl")):
            if any(x in f for x in AUTO_EXCLUDE):
                continue
            try:
                st = os.stat(f)
                if st.st_mtime >= cutoff:
                    targets.append((st.st_size, f))
            except OSError:
                pass
    if os.path.isdir(CODEX_DIR):
        if days <= 0:
            for f in glob.glob(os.path.join(CODEX_DIR, "**", "rollout-*.jsonl"), recursive=True):
                try:
                    targets.append((os.path.getsize(f), f))
                except OSError:
                    pass
        else:  # codex 按日期目录精确限定,避免扫全量
            import datetime
            for i in range(days + 1):
                d = datetime.date.today() - datetime.timedelta(days=i)
                dd = os.path.join(CODEX_DIR, f"{d.year}", f"{d.month:02d}", f"{d.day:02d}")
                if os.path.isdir(dd):
                    for f in glob.glob(os.path.join(dd, "rollout-*.jsonl")):
                        try:
                            targets.append((os.path.getsize(f), f))
                        except OSError:
                            pass

    lines_by_file = {}
    if targets:
        # LC_ALL=C 字节模式 + 按字节加权分桶(大文件独享一桶,消除长尾)
        import threading
        cenv = dict(os.environ, LC_ALL="C")
        nb = min(4, len(targets))
        buckets, loads = [[] for _ in range(nb)], [0] * nb
        for sz, f in sorted(targets, reverse=True):
            i = loads.index(min(loads))
            buckets[i].append(f)
            loads[i] += sz
        outs = [""] * nb

        def run(i):
            outs[i] = sh(["grep", "-i", "-m", "3", "--", q] + buckets[i], timeout=25, env=cenv)

        threads = [threading.Thread(target=run, args=(i,)) for i in range(nb)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        for out in outs:
            for line in out.splitlines():
                if ":" not in line:
                    continue
                f, content = line.split(":", 1)
                if f.endswith(".jsonl"):
                    lines_by_file.setdefault(f, []).append(content)
    alive_ids = set(load_cache().get("alive_ids", []))  # 走 5s 刷新写的缓存,省一次 discover
    cwdcache = cache.setdefault("cwd", {})
    titles = load_titles()

    def sid_of(f):
        if CLAUDE_DIR in f:
            return os.path.basename(f)[:-6]
        m = UUID_RE.search(os.path.basename(f))
        return m.group(0) if m else None

    # 标题命中:query 出现在用户命名里 → 直接算命中(内容不必匹配)
    for _, f in targets:
        t = titles.get(sid_of(f) or "") or ""
        if t and q.lower() in t.lower():
            lines_by_file.setdefault(f, [])

    results = []
    for f, contents in lines_by_file.items():
        if CLAUDE_DIR in f:
            tool, munged = "claude", os.path.basename(os.path.dirname(f))
            sid = os.path.basename(f)[:-6]
        else:
            tool, munged = "codex", None
            m = UUID_RE.search(os.path.basename(f))
            if not m:
                continue
            sid = m.group(0)
        try:
            st = os.stat(f)
        except OSError:
            continue
        snippet, hl = "", None
        for content in contents:
            try:
                obj = json.loads(content)
            except ValueError:
                continue
            _, text = extract_text(obj)
            p = text.lower().find(q.lower())
            if text and p >= 0:
                start = max(0, p - 30)
                before = ("…" if start > 0 else "") + text[start:p]
                match = text[p:p + len(q)]
                after = text[p + len(q):p + len(q) + 60] + "…"
                snippet = before + match + after
                hl = [["t", before], ["h", match], ["t", after]]
                break
        manual_title = titles.get(sid) or ""
        if not snippet and manual_title and q.lower() in manual_title.lower():
            snippet = f"📌 标题命中:{manual_title}"
        cwd = cwdcache.get(f)
        if not cwd:  # cwd 对同一会话文件永远不变 → 按路径永久缓存
            cwd = first_line_cwd(f) or (unmunge(munged) if munged else HOME)
            cwdcache[f] = cwd
        results.append(dict(session_id=sid, tool=tool, cwd=cwd,
                            digest=snippet or "(命中该会话)",
                            hl=hl,
                            title=manual_title,
                            title_source="manual" if manual_title else "",
                            last_active=int(st.st_mtime), size_mb=round(st.st_size / 1048576, 1),
                            alive=sid in alive_ids,
                            label=f"{tool}@{os.path.basename(cwd.rstrip('/')) or 'home'}"))
    results.sort(key=lambda x: -x["last_active"])
    out = dict(sessions=results[:20], elapsed=round(time.time() - t0, 2))
    sc[f"{q}|{days}"] = (time.time(), out)  # 同词 60s 结果缓存
    cache["search"] = sc
    save_cache(cache)
    print(json.dumps(out, ensure_ascii=False))


def main():
    op = sys.argv[1] if len(sys.argv) > 1 else ""
    if op == "list":
        cmd_list()
    elif op == "save":
        cmd_save(auto="--auto" in sys.argv)
    elif op == "restore":
        args = [a for a in sys.argv[2:] if not a.startswith("--")]
        only = None
        if "--only" in sys.argv:
            i = sys.argv.index("--only")
            if i + 1 < len(sys.argv):
                only = set(sys.argv[i + 1].split(","))
        cmd_restore(args[0] if args else None, use_tmux="--tmux" in sys.argv, only=only)
    elif op == "new":
        if len(sys.argv) < 4:
            print("[!] 用法: new <claude|codex> <cwd>")
            sys.exit(1)
        cmd_new(sys.argv[2], sys.argv[3])
    elif op == "kill-idle":
        cmd_kill_idle(dry="--list" in sys.argv)
    elif op == "search":
        if len(sys.argv) < 3:
            print("[!] 用法: search <关键词> [--days N | --all]")
            sys.exit(1)
        if "--all" in sys.argv:
            days = 0
        else:
            m = re.search(r"--days\s+(\d+)", " ".join(sys.argv))
            days = int(m.group(1)) if m else 14
        cmd_search(sys.argv[2], days)
    elif op == "history":
        cmd_history()
    elif op == "resume":
        if len(sys.argv) < 5:
            print("[!] 用法: resume <claude|codex> <cwd> <session_id>")
            sys.exit(1)
        cmd_resume(sys.argv[2], sys.argv[3], sys.argv[4])
    elif op == "focus":
        if len(sys.argv) < 3:
            print("[!] 用法: focus <tty>")
            sys.exit(1)
        cmd_focus(sys.argv[2])
    elif op == "trash":
        if len(sys.argv) < 5:
            print("[!] 用法: trash <claude|codex> <cwd> <session_id>")
            sys.exit(1)
        cmd_trash(sys.argv[2], sys.argv[3], sys.argv[4])
    elif op == "trash-list":
        cmd_trash_list()
    elif op == "trash-restore":
        if len(sys.argv) < 3:
            print("[!] 用法: trash-restore <session_id>")
            sys.exit(1)
        cmd_trash_restore(sys.argv[2])
    elif op == "trash-purge":
        if len(sys.argv) < 3:
            print("[!] 用法: trash-purge <session_id>")
            sys.exit(1)
        cmd_trash_purge(sys.argv[2])
    elif op == "trash-empty":
        cmd_trash_empty()
    elif op == "pin":
        if len(sys.argv) < 4:
            print("[!] 用法: pin <session_id> <1|0>")
            sys.exit(1)
        cmd_pin(sys.argv[2], sys.argv[3] == "1")
    elif op == "rename":
        if len(sys.argv) < 4:
            print("[!] 用法: rename <session_id> <标题(留空清除)>")
            sys.exit(1)
        cmd_rename(sys.argv[2], " ".join(sys.argv[3:]))
    elif op == "preview":
        if len(sys.argv) < 5:
            print("[!] 用法: preview <claude|codex> <cwd> <session_id>")
            sys.exit(1)
        cmd_preview(sys.argv[2], sys.argv[3], sys.argv[4])
    elif op == "kill":
        if len(sys.argv) < 3:
            print("[!] 用法: kill <pid>")
            sys.exit(1)
        cmd_kill(sys.argv[2])
    else:
        print(__doc__)
        sys.exit(1)


if __name__ == "__main__":
    main()
