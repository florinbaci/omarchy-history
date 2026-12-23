# History

**Find something you saw before from a few words, and open it again.** History
is an Omarchy shell plugin that keeps your browser history beyond the 90 days
browsers keep. Press **Super+H**, type "thermostat html page" or "paradise lost
video", and press Enter to reopen it.

Optionally, it also brings your apps back on their workspaces and screens after
a reboot.

![History searching for "z_offset": a web page and files that contain the word, with the matching line](preview.png)

| Pages you visited | Folders you saved work in |
|---|---|
| ![Searching "sovol pdf": shop pages and printer pages, newest first](screenshots/web-history.png) | ![Searching "propeller": the folders where propeller models were saved](screenshots/work-folders.png) |

*Folder paths and a few personal results are blurred in these screenshots.*

## Features

- **Search by description, not exact words.** Fuzzy matching across titles,
  YouTube channels and descriptions, and URLs: "thermostat" finds "Termostat apartament".
  Add *video*/*yt* or *artifact*/*page* to prefer that kind of result.
- **History kept for good** in a local PostgreSQL database, saved every 15
  minutes from Chrome, Brave, Chromium, Vivaldi, Edge and Firefox (every profile).
- **YouTube descriptions** are fetched in the background with `yt-dlp` (text only, no
  video), so you can search for what a video was *about*.
- **Claude artifacts** are recognised, so reopening one you closed takes a few words.
- **Where did I save that? (optional):** `worklog` notes the work files you save
  (video projects, images, 3D models, documents) and the window you were in.
  History then lists the **folder**, its app and the day, and Enter opens it.
  Apps you used are listed too, with the document that was open (an Obsidian
  note reopens on that note). Files are never moved or changed. `worklog today` shows the day's timeline.
- **Files on this PC (optional):** any file or folder in your home is found by
  **name** (the system's `plocate` index, refreshed nightly) and by **what is inside it**
  (documents, PDFs, notes and code, with [Recoll](https://www.recoll.org/)). A content
  match shows the line that matched. Add *pdf*, *docx*, *stl*, *photo* or *notes* to keep
  only that type, or *file* to list files first. The selected file has **Open** and **Show in
  folder** buttons; Show in folder opens the file manager with the file selected, ready to
  drag. Keys: Enter opens, Ctrl+Enter shows it in its folder.
  Setup: install `recoll`, put a `recoll.conf` in `~/.config/recoll/` (which folders, what
  to skip) and refresh it with a user timer running `recollindex` every hour.
- **A warning if saving stops.** If nothing was saved for 2 days, one
  notification says so, before history starts dropping out of the browser.
- **Reboot restore (optional):** `desk-session` saves which app is on which
  workspace and screen, and at login starts each app again in that order.
  Browsers reopen their own tabs, and a terminal running herdr, tmux, btop, yazi or nvim
  gets it back. It works with [Filmstrip](https://github.com/florinbaci/omarchy-filmstrip).
- **Paste to search:** Ctrl+V (or Shift+Insert) pastes copied text into the search box,
  as one line.
- **Terminal too:** `hist <words>` (fzf picker), `hist --status`.

## Install

```bash
omarchy plugin add https://github.com/florinbaci/omarchy-history
~/.config/omarchy/plugins/io.github.florinbaci.history/install.sh
```

Or install the plugin, press Super+H, and press Enter on "History isn't set up".

The installer asks before each step:

1. installs PostgreSQL and yt-dlp, creates the database `history` owned by you
   (Unix socket, peer auth: no password to manage);
2. puts `hist` and `desk-session` in `~/.local/bin`;
3. starts the 15-minute saving timer (`history-collect.timer`, systemd user);
4. adds the warning check to Hyprland autostart;
5. binds Super+H, if it's free;
6. optionally records the folders you save work in (installs `inotify-tools`);
7. optionally turns on reboot restore.

It is safe to run again. Every line it adds to your Hyprland config ends in
`-- omarchy-history`.

## Privacy

Your history is the most personal data on your PC. History keeps it **only on
this PC**, in a database only your user can read. It takes no screenshots and
records no page contents: only URL, title, time and, for YouTube, the public
description. If you turn on work files, window titles and the paths of saved files
are kept in `~/.local/state/history/work/`, outside the database. The file contents index lives in `~/.config/recoll/` and is read only by your user. The only network requests are `yt-dlp` metadata fetches, which you
turn off with `HISTORY_ENRICH_PER_RUN=0` in `~/.config/history/config`.

## Settings

`~/.config/history/config`:

| Key | Default | |
|---|---|---|
| `HISTORY_PGHOST` / `HISTORY_PGPORT` / `HISTORY_PGUSER` / `HISTORY_PGDATABASE` | `/run/postgresql` / `5432` / you / `history` | Point these elsewhere for a database on another machine; a password goes in `~/.pgpass`. |
| `HISTORY_TZ` | system | Time zone for the dates shown |
| `HISTORY_ENRICH_PER_RUN` | `20` | YouTube descriptions fetched per run, `0` = off |

## Remove

```bash
~/.config/omarchy/plugins/io.github.florinbaci.history/uninstall.sh          # keeps the history
~/.config/omarchy/plugins/io.github.florinbaci.history/uninstall.sh --purge  # deletes it too
omarchy plugin remove io.github.florinbaci.history
```

## Development

`python3 -m unittest discover -s tests`. After editing the QML, run `omarchy restart shell`
(the plugin reload can keep a stale copy).

## License

MIT
