#!/usr/bin/env bash
# History installer for Omarchy. Safe to run again: every step checks first.
#
# Basics, asked with yes as the default:
#   1. a local Postgres database of its own (peer auth over the Unix socket, no password)
#   2. `hist` and `desk-session` on your PATH (~/.local/bin)
#   3. Super+H opens the History panel (if Super+H is free)
# Optional, off unless you say yes to each one:
#   4. save browser history every 15 min (systemd user timer), and warn if saving stops
#   5. look up YouTube descriptions: sends the IDs of videos you watched to YouTube
#   6. remember which folders you saved work in (worklog)
#   7. bring apps back on their workspaces after a reboot
#
# Options: --yes      accept the basics without asking; optional steps stay off
#          --save --youtube --work --restore                turn that step on
#          --no-save --no-youtube --no-work --no-restore    skip it without asking
#          --no-key   skip Super+H
# Existing files, commands and databases that History didn't create are never
# replaced. Every line added to Hyprland config ends in "-- omarchy-history";
# uninstall.sh removes exactly those lines.
set -euo pipefail

here=$(dirname "$(readlink -f "$0")")
cfg_dir="$HOME/.config/history"
cfg="$cfg_dir/config"
hypr="$HOME/.config/hypr"
units="$HOME/.config/systemd/user"
tag="-- omarchy-history"
plugin_id="io.github.florinbaci.history"
data=/var/lib/postgres/data
# shellcheck source=lib/setup.sh
. "$here/lib/setup.sh"

yes=0 key=1 save=ask youtube=ask work=ask restore=ask
for a in "$@"; do
  case "$a" in
    --yes) yes=1 ;;
    --save) save=yes ;;         --no-save) save=no ;;
    --youtube) youtube=yes ;;   --no-youtube) youtube=no ;;
    --work) work=yes ;;         --no-work) work=no ;;
    --restore) restore=yes ;;   --no-restore) restore=no ;;
    --no-key) key=0 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "unknown option: $a" >&2; exit 2 ;;
  esac
done

# A basic step: Enter means yes.
ask() {
  [ "$yes" = 1 ] && return 0
  local a=n; read -rp "  $1 [Y/n] " a || return 1
  [[ -z $a || $a =~ ^[Yy] ]]
}
# An optional step: only an explicit yes (typed, or its own flag) turns it on.
opt_in() {
  case "$1" in yes) return 0 ;; no) return 1 ;; esac
  [ "$yes" = 1 ] && return 1
  local a=n; read -rp "  $2 [y/N] " a || return 1
  [[ $a =~ ^[Yy] ]]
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
  id=$(tr -d - < /proc/sys/kernel/random/uuid | cut -c1-12)
  db="omarchy_history_$id"
  note "Installs PostgreSQL, starts it, and creates a new database for History"
  note "alone ($db), owned by you. Needs sudo."
  ask "Set up a local database?" || { echo "Nothing installed."; exit 1; }
  sudo pacman -S --needed --noconfirm postgresql python
  if ! sudo test -f "$data/PG_VERSION"; then
    sudo install -d -o postgres -g postgres -m 700 "$data"
    # Btrfs (Omarchy's default): no copy-on-write for database files.
    if [ "$(stat -f -c %T "$data")" = btrfs ]; then sudo chattr +C "$data" 2>/dev/null || true; fi
    # Peer auth: each Linux user reaches only their own role. (initdb's own
    # default would let any local user in as anyone.)
    sudo -u postgres initdb --locale=C.UTF-8 --encoding=UTF8 --auth-local=peer --auth-host=reject -D "$data" >/dev/null
    ok "database cluster created in $data"
  fi
  sudo systemctl enable --now postgresql >/dev/null 2>&1
  for _ in $(seq 40); do pg_isready -q -h "$sock" && break; sleep 0.5; done
  pg_isready -q -h "$sock" || { echo "Postgres did not start: systemctl status postgresql" >&2; exit 1; }
  pgq() { sudo -u postgres psql -X -Atq -v ON_ERROR_STOP=1 -h "$sock" "$@"; }
  [ "$(pgq -c "select 1 from pg_roles where rolname = '$me'")" = 1 ] || sudo -u postgres createuser -h "$sock" "$me"
  # Fails if the name exists: a database we didn't create is never reused.
  sudo -u postgres createdb -h "$sock" -O "$me" "$db"
  pgq -d "$db" -c 'create extension if not exists pg_trgm' -c 'create extension if not exists unaccent'
  db_query -v ON_ERROR_STOP=1 -d "$db" -c "comment on database $db is 'omarchy-history:$id'"
  mkdir -p "$cfg_dir"
  (umask 077; cat > "$cfg" <<EOF
# History settings. Local Postgres over its Unix socket, peer auth (no password).
HISTORY_PGHOST=$sock
HISTORY_PGPORT=5432
HISTORY_PGUSER=$me
HISTORY_PGDATABASE=$db
# Marks the database as created by this install; uninstall.sh --purge checks it.
HISTORY_INSTALL_ID=$id
# Empty: the system time zone.
HISTORY_TZ=
# YouTube videos looked up per run. 0 = off: nothing is sent to YouTube.
HISTORY_ENRICH_PER_RUN=0
EOF
  )
  ok "database $db ready, settings in $cfg"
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
for b in hist desk-session; do link_command "$b" && ok "$b in ~/.local/bin"; done
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) note "(~/.local/bin is not on your PATH in this shell)";; esac

# ---- 3. key -----------------------------------------------------------------
bold "3/7  Super+H opens History"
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
elif ask "Bind Super+H?"; then
  add_line "$hypr/bindings.lua" "$bind_line" && hyprctl reload >/dev/null 2>&1 && ok "Super+H"
else
  note "skipped"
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

# ---- 4. saving every 15 min -------------------------------------------------
bold "4/7  Save browser history every 15 minutes (optional)"
note "Copies the address, title and time of every page you visit, from all your"
note "browsers and profiles, into the database on this PC, and keeps it for good."
note "Without it there is no web history to search."
saving=0
if unit_is_ours "$units/history-collect.timer" && systemctl --user is-enabled history-collect.timer >/dev/null 2>&1; then
  [ "$save" = no ] || { saving=1; ok "already on"; }
elif opt_in "$save" "Turn it on?"; then
  saving=1
fi
if [ "$saving" = 1 ]; then
  mkdir -p "$units"
  if write_unit "$units/history-collect.service" <<EOF && write_unit "$units/history-collect.timer" <<'EOT'
[Unit]
Description=History: save browser history

[Service]
Type=oneshot
ExecStart=/usr/bin/python3 "$here/bin/history-collect"
TimeoutStartSec=15min
EOF
[Unit]
Description=History: save browser history every 15 min

[Timer]
OnStartupSec=3min
OnUnitActiveSec=15min
Persistent=true

[Install]
WantedBy=timers.target
EOT
  then
    systemctl --user daemon-reload
    systemctl --user enable --now history-collect.timer >/dev/null 2>&1
    ok "history-collect.timer on"
    note "first save (can take a moment)…"
    python3 "$here/bin/history-collect" --no-enrich | sed 's/^/  /' || true
    if add_line "$hypr/autostart.lua" "o.launch_on_start($(lua_str "$here/bin/history-check"))"; then
      pgrep -f "$here/bin/history-check" >/dev/null || setsid -f "$here/bin/history-check" </dev/null >/dev/null 2>&1
      ok "checks every 6 h, one notification if nothing was saved for 2 days"
    else
      note "no $hypr/autostart.lua: start $here/bin/history-check at login yourself"
    fi
  else
    saving=0
    note "not turned on: a unit with this name already exists and isn't History's"
  fi
else
  note "off (install.sh --save turns it on)"
fi

# ---- 5. YouTube descriptions ------------------------------------------------
bold "5/7  Look up YouTube descriptions (optional)"
note "So you can search for what a video was about. This SENDS DATA OUT: for each"
note "YouTube video you watched, its video ID goes to youtube.com (through yt-dlp,"
note "from your IP address, not signed in), up to 20 videos every 15 minutes."
note "Nothing else in your history is sent."
per_run=$(cfg_get HISTORY_ENRICH_PER_RUN)
if [ "$youtube" = no ]; then
  cfg_set HISTORY_ENRICH_PER_RUN 0; note "off"
elif [[ $per_run =~ ^[1-9][0-9]*$ ]]; then
  ok "already on ($per_run per run; install.sh --no-youtube turns it off)"
elif [ "$saving" = 0 ]; then
  note "off (needs step 4)"
elif opt_in "$youtube" "Send these video IDs to YouTube?"; then
  command -v yt-dlp >/dev/null || sudo pacman -S --needed --noconfirm yt-dlp
  cfg_set HISTORY_ENRICH_PER_RUN 20
  ok "on (install.sh --no-youtube turns it off)"
else
  note "off, nothing is sent"
fi

# ---- 6. work files ----------------------------------------------------------
bold "6/7  Remember what you worked on (optional)"
note "Notes the window you are in and the videos, images, 3D models and documents"
note "you save, so you can find the folder later. No screenshots, only on this PC."
if opt_in "$work" "Turn it on?"; then
  command -v inotifywait >/dev/null || sudo pacman -S --needed --noconfirm inotify-tools
  link_command worklog || true
  if add_line "$hypr/autostart.lua" "o.launch_on_start($(lua_str "$here/bin/worklog run"))"; then
    pgrep -f "$here/bin/worklog run" >/dev/null || setsid -f "$here/bin/worklog" run </dev/null >/dev/null 2>&1
    ok "on (worklog today, worklog status)"
  else
    note "no $hypr/autostart.lua: start $here/bin/worklog run at login yourself"
  fi
else
  note "not changed (install.sh --work turns it on)"
fi

# ---- 7. restore after reboot ------------------------------------------------
bold "7/7  Bring apps back after a reboot (optional)"
note "Saves which app is on which workspace and screen; at login starts them again"
note "in that order (browsers reopen their own tabs, terminals their herdr/tmux)."
if opt_in "$restore" "Turn it on?"; then
  if add_line "$hypr/autostart.lua" "o.launch_on_start($(lua_str "$here/bin/desk-session run"))"; then
    pgrep -f "desk-session (run|watch)" >/dev/null || setsid -f "$here/bin/desk-session" watch </dev/null >/dev/null 2>&1
    ok "on; saving now, restoring from the next login (desk-session show)"
  else
    note "no $hypr/autostart.lua: start $here/bin/desk-session run at login yourself"
  fi
else
  note "not changed (install.sh --restore turns it on)"
fi

hyprctl reload >/dev/null 2>&1 || true
bold "Done."
note "Search: Super+H, or in a terminal: hist <a few words>"
note "Status: hist --status        Remove: $here/uninstall.sh"
