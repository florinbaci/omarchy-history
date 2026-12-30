# Shared by install.sh and uninstall.sh: what belongs to this plugin, and how
# that is checked. Nothing is replaced or deleted unless these say it is ours.
# Expects: here (the plugin's folder), cfg (the settings file).

unit_mark="# Managed by omarchy-history"
sock="${HISTORY_PGSOCKET:-/run/postgresql}"
me=$(id -un)

bold() { printf '\n\033[1m%s\033[0m\n' "$*"; }
ok() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
note() { printf '  %s\n' "$*"; }

cfg_get() { [ -f "$cfg" ] && sed -n "s/^$1=//p" "$cfg" | tail -n1; }
cfg_set() {
  if grep -q "^$1=" "$cfg"; then sed -i "s|^$1=.*|$1=$2|" "$cfg"; else printf '%s=%s\n' "$1" "$2" >> "$cfg"; fi
}

# ---- commands in ~/.local/bin ----
link_is_ours() { [ -L "$HOME/.local/bin/$1" ] && [ "$(readlink -f "$HOME/.local/bin/$1")" = "$(readlink -f "$here/bin/$1")" ]; }
link_command() {
  local l="$HOME/.local/bin/$1"
  link_is_ours "$1" && return 0
  if [ -e "$l" ] || [ -L "$l" ]; then
    note "kept your existing $l; run this one as $here/bin/$1"
    return 1
  fi
  mkdir -p "$HOME/.local/bin"
  ln -s "$here/bin/$1" "$l"
}

# ---- systemd user units ----
# Ours: carries our mark, or (version 0.1.0, unmarked) runs our collector.
unit_is_ours() {
  [ -f "$1" ] || return 1
  grep -qxF "$unit_mark" "$1" && return 0
  local service="${1%.*}.service"
  grep -qF "$here/bin/history-collect" "$service" 2>/dev/null || return 1
  [ "$1" = "$service" ] || grep -qxF "Description=History: save browser history every 15 min" "$1"
}
# write_unit FILE  (contents on stdin). An existing file that isn't ours stays.
write_unit() {
  local new; new=$(printf '%s\n' "$unit_mark"; cat)
  if [ -e "$1" ] || [ -L "$1" ]; then
    if ! unit_is_ours "$1"; then note "kept your existing $1"; return 1; fi
    [ "$(cat "$1")" = "$new" ] && return 0
    cp "$1" "$1.bak.$(date +%s)"
  fi
  printf '%s\n' "$new" > "$1"
}

# ---- database ----
db_query() { psql -X -Atq -w -h "$sock" -U "$me" "$@"; }

# True only for a local database that this install created: the settings name
# it by this install's id, the database carries the same id, and you own it.
db_is_ours() {
  local id db
  id=$(cfg_get HISTORY_INSTALL_ID); db=$(cfg_get HISTORY_PGDATABASE)
  [[ $id =~ ^[0-9a-f]{12}$ ]] || return 1
  [ "$db" = "omarchy_history_$id" ] || return 1
  [ "$(cfg_get HISTORY_PGHOST)" = "$sock" ] && [ "$(cfg_get HISTORY_PGUSER)" = "$me" ] || return 1
  [ "$(db_query -d "$db" -c "select shobj_description(oid, 'pg_database') || '|' || pg_get_userbyid(datdba)
      from pg_database where datname = current_database()" 2>/dev/null)" = "omarchy-history:$id|$me" ]
}
