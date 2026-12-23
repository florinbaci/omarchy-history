"""Files on this PC: by name (plocate's nightly index) and by what is inside them (Recoll).

Read by `hist`. Both indexes are local; nothing leaves the PC. Either one missing just
means fewer results, never an error in the panel.
"""
import base64
import os
import re
import shutil
import subprocess
from pathlib import Path
from urllib.parse import unquote

HOME = str(Path.home())
RECOLL_CONF = os.path.join(HOME, ".config/recoll")
# Never interesting: hidden folders, caches, build output, datasets, compiled files.
NOISE_RE = re.compile(r"/(\.|node_modules/|__pycache__/|site-packages/|venv/|build/|dist/|target/"
                      r"|Android/Sdk/|garbage_robot/data/|google_photos/)"
                      r"|\.(pyc|class|dex|so|o|len|flat|tab|at|map|lock)$")
# Old copies: still found, but after the real thing.
OLD_RE = re.compile(r"/(backups?|unused|old)/|\.bak|\.orig$|~$", re.I)
# Words that name a file type rather than the file.
TYPE_WORDS = {"pdf": ("pdf",), "docx": ("docx", "doc"), "word": ("docx", "doc", "odt"),
              "excel": ("xlsx", "xls", "ods"), "stl": ("stl",), "gcode": ("gcode",),
              "photo": ("jpg", "jpeg", "png", "heic", "webp"), "poza": ("jpg", "jpeg", "png", "heic"),
              "markdown": ("md",), "note": ("md",), "notes": ("md",)}


def _types(terms):
    exts, rest = set(), []
    for t in terms:
        if t in TYPE_WORDS:
            exts.update(TYPE_WORDS[t])
        else:
            rest.append(t)
    return rest, exts


def _ext(p):
    n = os.path.basename(p)
    return n.rsplit(".", 1)[-1].lower() if "." in n else ""


def _entry(path, why, snippet=""):
    try:
        st = os.stat(path)
    except OSError:
        return None                      # deleted since the index was built
    isdir = os.path.isdir(path)
    where = os.path.dirname(path)
    return {"url": path, "title": os.path.basename(path) or path,
            "where": "~" + where[len(HOME):] if where.startswith(HOME) else where,
            "folder": isdir, "why": why, "snippet": snippet, "at": st.st_mtime}


def by_name(terms, exts=(), limit=8):
    """Files and folders under home whose path has every word, the name counting most."""
    if not terms or not shutil.which("locate"):
        return []
    try:
        out = subprocess.run(["locate", "-i", "-0", "-l", "20000", HOME + "/", *terms],
                             capture_output=True, timeout=3).stdout
    except (subprocess.TimeoutExpired, OSError):
        return []
    found = []
    for raw in out.split(b"\0"):
        p = raw.decode(errors="replace")
        rel = p[len(HOME):]
        if not p.startswith(HOME + "/") or NOISE_RE.search(rel):
            continue
        if exts and _ext(p) not in exts:
            continue
        name = os.path.basename(p).lower()
        low = rel.lower()
        if not all(t in low for t in terms):
            continue
        in_name = sum(t in name for t in terms)
        if in_name == 0:
            continue                     # only the folder above matched: that folder is listed itself
        found.append((p, in_name))
    # A folder named after the words stands for everything in it that matches too.
    tops = {p for p, n in found if n == len(terms) and os.path.isdir(p)}
    kept = [(p, n) for p, n in found
            if not any(p.startswith(t + "/") for t in tops)]
    kept.sort(key=lambda x: (-x[1], bool(OLD_RE.search(x[0])), x[0].count("/"), x[0]))
    res = []
    for p, _ in kept:
        e = _entry(p, "name")
        if e:
            res.append(e)
        if len(res) >= limit:
            break
    return res


def _b64(s):
    try:
        return base64.b64decode(s).decode(errors="replace")
    except ValueError:
        return ""


def _snippet(abstract, terms):
    """The first piece of the abstract that has one of the words, trimmed to a line."""
    parts = [p.strip() for p in abstract.replace("\n", " ").split("...") if p.strip()]
    for p in parts:
        if any(t in p.lower() for t in terms):
            return re.sub(r"\s+", " ", p)[:160]
    return re.sub(r"\s+", " ", parts[0])[:160] if parts else ""


def by_content(terms, exts=(), limit=8):
    """Documents, notes and code that contain every word (Recoll; English word forms count)."""
    if not terms or not shutil.which("recollq") or not os.path.isdir(os.path.join(RECOLL_CONF, "xapiandb")):
        return []
    q = " ".join('"%s"' % t.replace('"', "") for t in terms)   # each word quoted: no query syntax
    if exts:
        q += " ext:" + ",".join(sorted(exts))
    try:
        out = subprocess.run(["recollq", "-c", RECOLL_CONF, "-n", "0-40", "-F", "url abstract", "-q", q],
                             capture_output=True, text=True, timeout=4).stdout
    except (subprocess.TimeoutExpired, OSError):
        return []
    hits = []
    for rank, line in enumerate(out.splitlines()[2:]):       # 2 header lines: the query, the count
        f = line.split(" ")
        if len(f) < 2:
            continue
        url = _b64(f[0])
        if not url.startswith("file://"):
            continue
        p = unquote(url[7:]).split("|")[0]                  # "file.zip|inner" -> the zip itself
        if NOISE_RE.search(p[len(HOME):]):
            continue
        hits.append((bool(OLD_RE.search(p)), rank, p, _snippet(_b64(f[1]), terms)))
    hits.sort()
    res, seen = [], set()
    for _, _, p, snip in hits:
        if p in seen:
            continue
        seen.add(p)
        e = _entry(p, "content", snip)
        if e:
            res.append(e)
        if len(res) >= limit:
            break
    return res


def search(terms, limit=10, skip=()):
    """Name matches first, then files that only have the words inside them."""
    terms = [t.lower() for t in terms if t.strip()]
    terms, exts = _types(terms)
    if not terms:
        return []
    skip = set(skip)
    names = [e for e in by_name(terms, exts) if e["url"] not in skip]
    have = skip | {e["url"] for e in names}
    inside = [e for e in by_content(terms, exts)
              if e["url"] not in have and not any(e["url"].startswith(n["url"] + "/") for n in names)]
    out = names[:6] + inside
    return out[:limit]
