"""Work folders: which folders you saved work in, and when. Read by `hist` and `worklog`.

Sources: the saves `worklog run` recorded, and the recent lists apps keep (Kdenlive, GTK).
They only tell WHICH folders matter; what is in a folder, and how new it is, is read from
the disk, so a save the recorder missed still shows up and a deleted folder doesn't.
"""
import difflib
import json
import os
import re
import time
import unicodedata
from datetime import datetime
from pathlib import Path
from urllib.parse import unquote

HOME = Path.home()
STATE = HOME / ".local/state/history/work"

# Closed list: files that are work, not noise. Code and notes are left out on purpose
# (editors and agents write them all day); their window titles still show up.
WORK_EXT = {
    # video and audio
    "kdenlive", "mlt", "mp4", "mkv", "mov", "webm", "avi", "wav", "mp3", "flac", "ogg", "m4a", "aup3",
    # images and drawings
    "png", "jpg", "jpeg", "webp", "svg", "kra", "xcf", "psd", "ora", "gif",
    # 3D and printing
    "blend", "stl", "3mf", "step", "stp", "fcstd", "scad", "gcode", "obj", "f3d",
    # office
    "odt", "ods", "odp", "docx", "xlsx", "pptx", "doc", "xls", "ppt", "pdf", "epub",
}
# Never work: hidden folders, build output, and Kdenlive's cache (a long number, thumbnails).
NOISE_RE = re.compile(r"/(node_modules|__pycache__|build|dist|venv|site-packages|from-claude|raw"
                      r"|videothumbs|audiothumbs|\d{10,})/|/\.")
# Files only one app makes say which app the folder belongs to.
APPS = {"kdenlive": "Kdenlive", "aup3": "Audacity", "kra": "Krita", "xcf": "GIMP", "blend": "Blender",
        "fcstd": "FreeCAD", "scad": "OpenSCAD", "odt": "LibreOffice", "ods": "LibreOffice",
        "odp": "LibreOffice"}
# Folders where unrelated things land: their files are listed one by one.
CATCH_ALL = {HOME, *(HOME / d for d in ("Downloads", "Documents", "Pictures", "Videos", "Music",
                                        "Desktop", "Pictures/Screenshots"))}


def ext(path):
    name = os.path.basename(path)
    return name.rsplit(".", 1)[-1].lower() if "." in name else ""


def is_work(path):
    return ext(path) in WORK_EXT and not NOISE_RE.search(path)


def records(days=None):
    for f in sorted(STATE.glob("*.jsonl")):
        if days and f.stem not in days:
            continue
        with f.open() as fh:
            for line in fh:
                try:
                    yield json.loads(line)
                except ValueError:
                    pass


def kdenlive_recent():
    rc, out, sect = HOME / ".config/kdenliverc", [], None
    if rc.exists():
        for line in rc.read_text(errors="replace").splitlines():
            if line.startswith("["):
                sect = line
            elif sect == "[Recent Files]" and "=" in line:
                out.append(os.path.expandvars(line.split("=", 1)[1]))
    return [p for p in out if p.startswith("/")]


def xbel_recent():
    f = HOME / ".local/share/recently-used.xbel"
    if not f.exists():
        return []
    return [unquote(m) for m in re.findall(r'<bookmark href="file://([^"]+)"', f.read_text(errors="replace"))]


def plain(s):
    """Lower case, no accents, punctuation as spaces."""
    s = "".join(c for c in unicodedata.normalize("NFKD", s.lower()) if not unicodedata.combining(c))
    return " ".join(re.sub(r"[\W_]+", " ", s).split())


def short(path):
    return "~" + str(path)[len(str(HOME)):]


def _files(folder):
    out = []
    try:
        with os.scandir(folder) as it:
            for e in it:
                if is_work(e.path) and e.is_file():
                    out.append((e.stat().st_mtime, e.name))
    except OSError:
        pass
    return sorted(out, reverse=True)


def folders():
    """Every known work folder that still exists, newest first."""
    known = {r["path"] for r in records() if r.get("t") == "save"}
    known.update(kdenlive_recent(), xbel_recent())
    known = {p for p in known if is_work(p) and p.startswith(f"{HOME}/")}
    out = []
    for d in {Path(p).parent for p in known}:
        if d in CATCH_ALL:
            continue
        files = _files(d)
        if files:
            names = [n for _, n in files]
            apps = list(dict.fromkeys(APPS[ext(n)] for n in names if ext(n) in APPS))
            title = " / ".join(d.relative_to(HOME).parts[-2:]).removeprefix("Downloads / ")
            out.append({"dir": str(d), "title": title, "where": short(d), "files": names,
                        "app": ", ".join(apps), "at": files[0][0]})
    for p in known:
        if Path(p).parent in CATCH_ALL and os.path.isfile(p):
            out.append({"dir": os.path.dirname(p), "title": os.path.basename(p),
                        "where": short(os.path.dirname(p)), "files": [], "app": APPS.get(ext(p), ""),
                        "at": os.path.getmtime(p)})
    return sorted(out, key=lambda f: -f["at"])


def _hit(term, text):
    words = text.split()
    if len(term) <= 3:                       # "elf" must not match "shelf"
        return any(w.startswith(term) for w in words)
    return term in text or (len(term) >= 5 and bool(difflib.get_close_matches(term, words, 1, 0.8)))


def search(terms, limit=8, among=None):
    """Folders where every word matches the path, the app or a file name."""
    terms = [t for w in terms for t in plain(w).split()]
    if not terms:
        return []
    found = []
    for f in folders() if among is None else among:
        top = plain(f["title"])
        place = plain(f["where"] + " " + f["title"] + " " + f["app"])
        left = [t for t in terms if not _hit(t, place)]
        matched = []
        if left:
            names = [(n, plain(n)) for n in f["files"]]
            if not all(any(_hit(t, p) for _, p in names) for t in left):
                continue
            matched = [n for n, p in names if any(_hit(t, p) for t in left)]
        found.append((sum(_hit(t, top) for t in terms), f["at"], {**f, "matched": matched}))
    found.sort(key=lambda x: (-x[0], -x[1]))
    return [f for _, _, f in found[:limit]]


def recent(days=14, limit=5, among=None):
    since = time.time() - days * 86400
    return [{**f, "matched": []} for f in (folders() if among is None else among) if f["at"] > since][:limit]


def recorder_problem():
    """None if recording works or was never turned on, else what is wrong."""
    pid = STATE / "run.pid"
    if not pid.exists():
        return None
    try:
        if b"worklog" in Path(f"/proc/{int(pid.read_text())}/cmdline").read_bytes():
            return None
    except (OSError, ValueError):
        pass
    beat = STATE / "heartbeat"
    last = datetime.fromtimestamp(beat.stat().st_mtime).strftime("%Y-%m-%d %H:%M") if beat.exists() else "never"
    return f"work files are not being recorded (last alive: {last}). Start it: worklog run"


# ---------------------------------------------------------------- apps and what was open in them

# Not listed as apps: browsers (their pages are), terminals, file managers (folders are), dialogs.
NOT_APPS = re.compile(r"^(brave-browser|chromium|google-chrome|firefox|zen|vivaldi.*|microsoft-edge|foot|footclient"
                      r"|alacritty|kitty|com\.mitchellh\.ghostty|folio|org\.gnome\.nautilus|org\.omarchy\.(yazi"
                      r"|screensaver.*)|.*-chooser|xdg-desktop-portal.*)$", re.I)


def _desktop_entries():
    out = []
    for d in (HOME / ".local/share/applications", Path("/usr/share/applications")):
        for f in d.glob("*.desktop"):
            try:
                main = f.read_text(errors="replace").split("\n[Desktop Action", 1)[0]
            except OSError:
                continue
            get = dict(re.findall(r"^(Name|StartupWMClass|NoDisplay)=(.*)$", main, re.M))
            out.append((f.stem, get.get("Name", f.stem), get.get("StartupWMClass", ""), get.get("NoDisplay") == "true"))
    return out


def _app(cls, entries):
    """Window class -> (desktop id or "", name)."""
    low, last = cls.lower(), cls.lower().rsplit(".", 1)[-1]
    for test in (lambda e: e[2].lower() == low, lambda e: e[0].lower() == low,
                 lambda e: e[0].lower() == last and not e[3],
                 lambda e: len(e[0]) > 4 and low.startswith(e[0].lower() + "-") and not e[3]):
        for e in entries:
            if test(e):
                return e[0], e[1]
    return "", last.capitalize()


def document(cls, title):
    """The document a window title names, or "" (titles like "Untitled" or "Rendering")."""
    title = re.sub(r"^[*●•\s]+", "", title or "")
    parts = re.split(r"\s+[-—–]\s+", title)
    if "obsidian" in cls.lower():
        note = " - ".join(parts[:-2])
        return "" if note in ("", "New tab") else note
    for p in reversed(parts):
        if re.search(r"\.[A-Za-z][A-Za-z0-9]{0,6}$", p) and not p.lower().startswith("untitled"):
            return p.strip()
    return ""


def _note_url(title, note):
    """obsidian:// link for a note, if its file is still in the vault the title names."""
    from urllib.parse import quote
    vault = re.split(r"\s+-\s+", title)[-2]
    try:
        vaults = json.loads((HOME / ".config/obsidian/obsidian.json").read_text())["vaults"].values()
    except (OSError, ValueError, KeyError):
        return ""
    for v in vaults:
        if os.path.basename(v["path"]) == vault:
            for root, dirs, files in os.walk(v["path"]):
                dirs[:] = [d for d in dirs if not d.startswith(".")]
                if note + ".md" in files:
                    return "obsidian://open?path=" + quote(os.path.join(root, note + ".md"), safe="")
    return ""


def _file_url(doc):
    """The file itself, when a known work folder still has one with this name."""
    if ext(doc) not in WORK_EXT:
        return ""
    for f in folders():
        if doc in f["files"]:
            return os.path.join(f["dir"], doc)
        if doc == f["title"] and not f["files"]:
            return os.path.join(f["dir"], doc)
    return ""


def apps(terms=(), limit=6, recs=None, entries=None):
    """Apps you used and the documents open in them, newest first."""
    terms = [t for w in terms for t in plain(w).split()]
    seen = {}
    for r in records() if recs is None else recs:
        if r.get("t") == "focus" and r["class"] and not NOT_APPS.match(r["class"]):
            key = (r["class"], document(r["class"], r["title"]))
            if key not in seen or r["end"] > seen[key][0]:
                seen[key] = (r["end"], r["title"])
    if not seen:
        return []
    entries = _desktop_entries() if entries is None else entries
    out = []
    for (cls, doc), (end, title) in sorted(seen.items(), key=lambda kv: kv[1][0], reverse=True):
        desk, name = _app(cls, entries)
        if not all(_hit(t, plain(f"{doc} {name} {cls}")) for t in terms):
            continue
        url = (_note_url(title, doc) if "obsidian" in cls.lower() else _file_url(doc)) if doc else ""
        url = url or (f"app:{desk}" if desk else "")
        if url:
            out.append({"url": url, "title": doc or name, "app": name if doc else "", "day": end[:10]})
        if len(out) == limit:
            break
    return out
