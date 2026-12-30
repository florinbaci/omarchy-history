"""Shared bits for History: settings and talking to Postgres through psql.

Settings live in ~/.config/history/config as KEY=value lines (written by
install.sh). Defaults: a local Postgres reached over its Unix socket with peer
auth (no password), database "history", the system time zone.
"""
import os, subprocess

CONFIG = os.path.expanduser("~/.config/history/config")
DEFAULTS = {
    "HISTORY_PGHOST": "/run/postgresql",
    "HISTORY_PGPORT": "5432",
    "HISTORY_PGUSER": os.environ.get("USER", ""),
    "HISTORY_PGDATABASE": "history",
    "HISTORY_TZ": "",
    "HISTORY_ENRICH_PER_RUN": "0",  # off: nothing is sent to YouTube
}


class NotSetUp(Exception):
    pass


class DbError(Exception):
    pass


def settings():
    s = dict(DEFAULTS)
    try:
        with open(CONFIG) as f:
            for line in f:
                line = line.strip()
                if line and not line.startswith("#") and "=" in line:
                    k, v = line.split("=", 1)
                    s[k.strip()] = v.strip().strip('"').strip("'")
    except FileNotFoundError:
        raise NotSetUp("History isn't set up on this PC yet")
    return s


def local_tz():
    try:
        return os.path.realpath("/etc/localtime").split("zoneinfo/", 1)[1]
    except (IndexError, OSError):
        return "UTC"


def psql(sql: str, **vars) -> str:
    s = settings()
    args = ["psql", "-h", s["HISTORY_PGHOST"], "-p", s["HISTORY_PGPORT"],
            "-U", s["HISTORY_PGUSER"], "-d", s["HISTORY_PGDATABASE"],
            "-X", "-q", "-At", "-F", "\t", "-v", "ON_ERROR_STOP=1", "-w"]
    for k, v in vars.items():
        args += ["-v", f"{k}={v}"]
    env = dict(os.environ, PGTZ=s["HISTORY_TZ"] or local_tz())
    try:
        r = subprocess.run(args, input=sql, text=True, capture_output=True,
                           timeout=300, env=env)
    except FileNotFoundError:
        raise DbError("psql is not installed (sudo pacman -S postgresql)")
    if r.returncode != 0:
        msg = r.stderr.strip()
        if "could not connect" in msg or "Connection refused" in msg or "No such file" in msg:
            where = s["HISTORY_PGHOST"] + ":" + s["HISTORY_PGPORT"]
            raise DbError(f"can't reach the history database ({where}); "
                          "is Postgres running? systemctl status postgresql")
        raise DbError(msg.splitlines()[-1] if msg else "psql failed")
    return r.stdout
