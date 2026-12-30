#!/usr/bin/env bash
# Remove what install.sh set up, and only that: files History didn't create stay.
# Keeps your saved history and settings unless you pass --purge, which deletes the
# database only if this install created it, and asks first.
# PostgreSQL itself stays installed. The panel plugin is removed with:
#   omarchy plugin remove io.github.florinbaci.history
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
cfg="$HOME/.config/history/config"
units="$HOME/.config/systemd/user"
tag="-- omarchy-history"
# shellcheck source=lib/setup.sh
. "$here/lib/setup.sh"
purge=0; [ "${1:-}" = --purge ] && purge=1

# Decide about both before removing either: an unmarked timer is recognised
# through its service.
ours=()
for u in history-collect.timer history-collect.service; do
  if unit_is_ours "$units/$u"; then ours+=("$u")
  elif [ -e "$units/$u" ]; then note "kept $units/$u (not created by History)"; fi
done
for u in "${ours[@]}"; do
  if [ "$u" = history-collect.timer ]; then systemctl --user disable --now "$u" >/dev/null 2>&1 || true; fi
  rm -f "$units/$u"
done
if [ "${#ours[@]}" -gt 0 ]; then systemctl --user daemon-reload; ok "timer removed"; fi

for f in "$HOME/.config/hypr/autostart.lua" "$HOME/.config/hypr/bindings.lua"; do
  if [ -f "$f" ] && grep -qF -- "$tag" "$f"; then
    cp "$f" "$f.bak.$(date +%s)"
    grep -vF -- "$tag" "$f" > "$f.tmp" || true
    mv "$f.tmp" "$f"
    ok "removed History lines from $f (backup kept)"
  fi
done
hyprctl reload >/dev/null 2>&1 || true

pkill -f "$here/bin/history-check" 2>/dev/null || true
pkill -f "$here/bin/desk-session" 2>/dev/null || true
for p in $(pgrep -f "$here/bin/worklog"); do pkill -P "$p" inotifywait 2>/dev/null || true; kill "$p" 2>/dev/null || true; done
for b in hist desk-session worklog; do
  if link_is_ours "$b"; then rm -f "$HOME/.local/bin/$b"; fi
done
ok "commands and background checks stopped"

if [ "$purge" = 0 ]; then
  note "Saved history kept (uninstall.sh --purge deletes it)."
  exit 0
fi

confirm() { local a=""; read -rp "  $1 Type yes: " a || true; [ "$a" = yes ]; }
db=$(cfg_get HISTORY_PGDATABASE || true)
if [ ! -f "$cfg" ]; then
  note "No settings in $cfg, so no database to delete."
elif db_is_ours; then
  if confirm "Delete ALL saved history (database $db on this PC)?"; then
    # As you, its owner, not as the Postgres administrator.
    dropdb -w -h "$sock" -U "$me" "$db"
    rm -rf "$HOME/.config/history"
    ok "database $db and settings deleted"
  else
    note "Database and settings kept."
  fi
else
  note "Database \"$db\" was NOT deleted: it can't be confirmed that this install"
  note "created it. If it is yours to delete, do that by hand; the connection"
  note "settings are still in $cfg."
fi
if [ -d "$HOME/.local/state/history" ] && confirm "Delete the work log and saved desktop layout (~/.local/state/history)?"; then
  rm -rf "$HOME/.local/state/history"
  ok "work log and layout deleted"
fi
