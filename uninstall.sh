#!/usr/bin/env bash
# Remove what install.sh set up. Keeps your history database and settings
# unless you pass --purge (drops the database "history" and ~/.config/history).
# PostgreSQL itself stays installed. The panel plugin is removed with:
#   omarchy plugin remove io.github.florinbaci.history
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
tag="-- omarchy-history"
purge=0; [ "${1:-}" = --purge ] && purge=1

systemctl --user disable --now history-collect.timer >/dev/null 2>&1 || true
rm -f "$HOME/.config/systemd/user/history-collect.service" "$HOME/.config/systemd/user/history-collect.timer"
systemctl --user daemon-reload
echo "✓ timer removed"

for f in "$HOME/.config/hypr/autostart.lua" "$HOME/.config/hypr/bindings.lua"; do
  if [ -f "$f" ] && grep -qF -- "$tag" "$f"; then
    cp "$f" "$f.bak.$(date +%s)"
    grep -vF -- "$tag" "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    echo "✓ removed History lines from $f (backup kept)"
  fi
done
hyprctl reload >/dev/null 2>&1 || true

pkill -f "$here/bin/history-check" 2>/dev/null || true
pkill -f "$here/bin/desk-session" 2>/dev/null || true
for p in $(pgrep -f "$here/bin/worklog"); do pkill -P "$p" inotifywait 2>/dev/null || true; kill "$p" 2>/dev/null || true; done
for b in hist desk-session worklog; do
  l="$HOME/.local/bin/$b"
  [ -L "$l" ] && [ "$(readlink -f "$l")" = "$here/bin/$b" ] && rm -f "$l"
done
echo "✓ commands and background checks stopped"

if [ "$purge" = 1 ]; then
  read -rp "Delete ALL saved history (database \"history\")? Type yes: " a
  if [ "$a" = yes ]; then
    sudo -u postgres dropdb --if-exists history
    rm -rf "$HOME/.config/history" "$HOME/.local/state/history"
    echo "✓ history database and settings deleted"
  fi
else
  echo "History database kept (uninstall.sh --purge deletes it)."
fi
