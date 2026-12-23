#!/usr/bin/env bash
# History installer for Omarchy. Safe to run again: every step checks first.
#
#   1. a local Postgres database "history" (peer auth over the Unix socket, no password)
#   2. `hist` and `desk-session` on your PATH (~/.local/bin)
#   3. saving browser history every 15 min (systemd user timer)
#   4. a warning if saving stops (Hyprland autostart)
#   5. Super+H opens the History panel (if Super+H is free)
#   6. optional: remember which folders you saved work in (worklog)
#   7. optional: bring apps back on their workspaces after a reboot
#
# Options: --yes (accept every step), --restore / --no-restore (step 7),
#          --no-work (skip step 6), --no-key (skip step 5).
# Every line added to Hyprland config ends in "-- omarchy-history"; uninstall.sh
# removes exactly those lines. Your history never leaves this PC.
set -euo pipefail

here=$(dirname "$(readlink -f "$0")")
cfg_dir="$HOME/.config/history"
cfg="$cfg_dir/config"
hypr="$HOME/.config/hypr"
units="$HOME/.config/systemd/user"
tag="-- omarchy-history"
plugin_id="io.github.florinbaci.history"
data=/var/lib/postgres/data

yes=0 restore=ask key=1 work=1
for a in "$@"; do
  case "$a" in
    --yes) yes=1 ;;
    --restore) restore=yes ;;
    --no-restore) restore=no ;;
    --no-key) key=0 ;;
    --no-work) work=0 ;;
    -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
    *) echo "unknown option: $a" >&2; exit 2 ;;
  esac
done

bold() { printf '\n\033[1m%s\033[0m\n' "$*"; }
ok() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
note() { printf '  %s\n' "$*"; }
ask() {
  [ "$yes" = 1 ] && return 0
  local a; read -rp "  $1 [Y/n] " a
  [[ -z $a || $a =~ ^[Yy] ]]
}
backup() { [ -f "$1" ] && cp "$1" "$1.bak.$(date +%s)"; }
lua_str() { local s=${1//\\/\\\\}; printf '"%s"' "${s//\"/\\\"}"; }
# Append a tagged line once (matched by its text).
add_line() {
  local file=$1 line=$2
  [ -f "$file" ] || return 1
  grep -qF -- "$line" "$file" && return 0
  backup "$file"
  printf '%s %s\n' "$line" "$tag" >> "$file"
}

# ---- 1. database ------------------------------------------------------------
bold "1/7  History database"
if [ -f "$cfg" ]; then
  ok "using the database already set up in $cfg"
else
  note "Installs PostgreSQL (and yt-dlp, for YouTube descriptions), starts it,"
  note "and creates the database \"history\" owned by you. Needs sudo."
  ask "Set up a local database?" || { echo "Nothing installed."; exit 1; }
  sudo pacman -S --needed --noconfirm postgresql python yt-dlp
  if ! sudo test -f "$data/PG_VERSION"; then
    sudo install -d -o postgres -g postgres -m 700 "$data"
    # Btrfs (Omarchy's default): no copy-on-write for database files.
    if [ "$(stat -f -c %T "$data")" = btrfs ]; then sudo chattr +C "$data" 2>/dev/null || true; fi
    sudo -u postgres initdb --locale=C.UTF-8 --encoding=UTF8 -D "$data" >/dev/null
    ok "database cluster created in $data"
  fi
  sudo systemctl enable --now postgresql >/dev/null 2>&1
  for _ in $(seq 40); do pg_isready -q -h /run/postgresql && break; sleep 0.5; done
  pg_isready -q -h /run/postgresql || { echo "Postgres did not start: systemctl status postgresql" >&2; exit 1; }
  pgq() { sudo -u postgres psql -X -Atq "$@"; }
  [ "$(pgq -c "select 1 from pg_roles where rolname = '$USER'")" = 1 ] || sudo -u postgres createuser "$USER"
  [ "$(pgq -c "select 1 from pg_database where datname = 'history'")" = 1 ] || sudo -u postgres createdb -O "$USER" history
  pgq -d history -c 'create extension if not exists pg_trgm' -c 'create extension if not exists unaccent'
  mkdir -p "$cfg_dir"
  cat > "$cfg" <<EOF
# History settings. Local Postgres over its Unix socket, peer auth (no password).
HISTORY_PGHOST=/run/postgresql
HISTORY_PGPORT=5432
HISTORY_PGUSER=$USER
HISTORY_PGDATABASE=history
# Empty: the system time zone.
HISTORY_TZ=
# YouTube videos described per run (0 turns it off).
HISTORY_ENRICH_PER_RUN=20
EOF
  chmod 600 "$cfg"
  ok "database \"history\" ready, settings in $cfg"
fi
python3 - "$here" <<'EOF'
import sys
sys.path.insert(0, sys.argv[1] + "/lib")
import historydb
historydb.psql(open(sys.argv[1] + "/schema.sql").read())
EOF
ok "tables up to date"

# ---- 2. commands ------------------------------------------------------------
bold "2/7  Commands"
mkdir -p "$HOME/.local/bin"
for b in hist desk-session; do ln -sfn "$here/bin/$b" "$HOME/.local/bin/$b"; done
ok "hist and desk-session in ~/.local/bin"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) note "(~/.local/bin is not on your PATH in this shell)";; esac

# ---- 3. saving every 15 min -------------------------------------------------
bold "3/7  Save browser history every 15 minutes"
mkdir -p "$units"
cat > "$units/history-collect.service" <<EOF
[Unit]
Description=History: save browser history

[Service]
Type=oneshot
ExecStart=/usr/bin/python3 $here/bin/history-collect
TimeoutStartSec=15min
EOF
cat > "$units/history-collect.timer" <<'EOF'
[Unit]
Description=History: save browser history every 15 min

[Timer]
OnStartupSec=3min
OnUnitActiveSec=15min
Persistent=true

[Install]
WantedBy=timers.target
EOF
systemctl --user daemon-reload
systemctl --user enable --now history-collect.timer >/dev/null 2>&1
ok "history-collect.timer on"
note "first save (can take a moment)…"
python3 "$here/bin/history-collect" --no-enrich | sed 's/^/  /' || true

# ---- 4. heartbeat -----------------------------------------------------------
bold "4/7  Warning if saving stops"
if add_line "$hypr/autostart.lua" "o.launch_on_start($(lua_str "$here/bin/history-check"))"; then
  pgrep -f "$here/bin/history-check" >/dev/null || setsid -f "$here/bin/history-check" </dev/null >/dev/null 2>&1
  ok "checks every 6 h, one notification if nothing was saved for 2 days"
else
  note "no $hypr/autostart.lua: start $here/bin/history-check at login yourself"
fi

# ---- 5. key -----------------------------------------------------------------
bold "5/7  Super+H opens History"
bind_line="o.bind(\"SUPER + H\", \"History\", \"omarchy-shell shell toggle $plugin_id\")"
if [ "$key" = 0 ]; then
  note "skipped (--no-key). Open it with: omarchy-shell shell toggle $plugin_id"
elif [ ! -f "$hypr/bindings.lua" ] || ! command -v hyprctl >/dev/null; then
  note "no Hyprland config here. Open it with: omarchy-shell shell toggle $plugin_id"
elif grep -qF "toggle $plugin_id" "$hypr/bindings.lua"; then
  ok "already bound"
elif hyprctl binds -j 2>/dev/null | python3 -c 'import json,sys
try: b = json.load(sys.stdin)
except ValueError: sys.exit(1)
sys.exit(0 if any(x.get("key") == "H" and x.get("modmask") == 64 for x in b) else 1)'; then
  note "Super+H is taken. Bind it yourself in $hypr/bindings.lua, e.g.:"
  note "  o.bind(\"SUPER + SHIFT + H\", \"History\", \"omarchy-shell shell toggle $plugin_id\")"
else
  add_line "$hypr/bindings.lua" "$bind_line" && hyprctl reload >/dev/null 2>&1 && ok "Super+H"
fi
# A freshly added plugin folder can take a moment to be noticed by the shell.
found=0
for _ in $(seq 10); do
  omarchy plugin list 2>/dev/null | grep -qF "$plugin_id" && { found=1; break; }
  sleep 0.5
done
if [ "$found" = 1 ]; then
  omarchy plugin enable "$plugin_id" >/dev/null 2>&1 && ok "panel enabled"
else
  note "panel not installed as a plugin yet: omarchy plugin add https://github.com/florinbaci/omarchy-history"
fi

# ---- 6. work files ----------------------------------------------------------
bold "6/7  Remember what you worked on (optional)"
note "Notes the window you are in and the videos, images, 3D models and documents"
note "you save, so you can find the folder later. No screenshots, only on this PC."
if [ "$work" = 1 ] && ask "Turn it on?"; then
  command -v inotifywait >/dev/null || sudo pacman -S --needed --noconfirm inotify-tools
  ln -sfn "$here/bin/worklog" "$HOME/.local/bin/worklog"
  if add_line "$hypr/autostart.lua" "o.launch_on_start($(lua_str "$here/bin/worklog run"))"; then
    setsid -f "$here/bin/worklog" run </dev/null >/dev/null 2>&1
    ok "on (worklog today, worklog status)"
  else
    note "no $hypr/autostart.lua: start $here/bin/worklog run at login yourself"
  fi
else
  note "off"
fi

# ---- 7. restore after reboot ------------------------------------------------
bold "7/7  Bring apps back after a reboot (optional)"
note "Saves which app is on which workspace and screen; at login starts them again"
note "in that order (browsers reopen their own tabs, terminals their herdr/tmux)."
if [ "$restore" = yes ] || { [ "$restore" = ask ] && ask "Turn it on?"; }; then
  if add_line "$hypr/autostart.lua" "o.launch_on_start($(lua_str "$here/bin/desk-session run"))"; then
    pgrep -f "desk-session (run|watch)" >/dev/null || setsid -f "$here/bin/desk-session" watch </dev/null >/dev/null 2>&1
    ok "on; saving now, restoring from the next login (desk-session show)"
  fi
else
  note "off (run install.sh --restore later to turn it on)"
fi

hyprctl reload >/dev/null 2>&1 || true
bold "Done."
note "Search: Super+H, or in a terminal: hist <a few words>"
note "Status: hist --status        Remove: $here/uninstall.sh"
