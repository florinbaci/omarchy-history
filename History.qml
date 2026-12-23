import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// History: type a few words, get folders you saved work in, and pages / YouTube
// videos / Claude artifacts you saw before. Enter opens one.
// Opened with `omarchy-shell shell toggle io.github.florinbaci.history` (Super+H).
Item {
  id: root

  property var shell: null
  property var manifest: null
  readonly property string pluginDir: decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^(file|qs):\/\//, "").replace(/\/$/, ""))
  readonly property string histBin: root.pluginDir + "/bin/hist"
  readonly property string installer: root.pluginDir + "/install.sh"
  // The history database isn't set up on this PC: offer the installer.
  property bool needsSetup: false

  property bool opened: false
  property string filterText: ""
  property int selectedIndex: 0
  property var results: []
  property bool showingRecent: true
  // "" ok, otherwise the measured reason the search can't run.
  property string errorText: ""
  // Part of the search failed (e.g. web history unreachable, work folders shown).
  property string warningText: ""
  property bool searching: false
  // Query to run once the one in flight finishes (null: none waiting).
  property var pendingQuery: null
  property string shownQuery: ""

  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property var borderSpec: Border.surfaceSpec("menu", "border", border, Math.max(1, Style.space(2)))
  property color scrim: Commons.Color.menu.scrim
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color selectedText: Commons.Color.menu.selectedText
  readonly property int cornerRadius: Style.cornerRadius
  property string fontFamily: Style.font.menuFamily
  property int contentMargin: Style.spacing.panelPadding
  property int headerHeight: Math.max(Style.space(34), Style.font.title + Style.spacing.controlPaddingY * 2)
  property int rowHeight: Math.max(Style.space(52), Style.font.body + Style.font.bodySmall + Style.space(26))
  property int cardWidth: Math.min(Style.space(760), panel.width - Style.gapsOut * 2)
  property int cardHeight: Math.min(Style.space(560), panel.height - Style.gapsOut * 2)

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ---- overlay contract ---------------------------------------------------

  function open(payloadJson) {
    root.opened = true
    // Optional {"query": "..."}: open with a search already typed.
    var payload = null
    try { payload = JSON.parse(payloadJson || "{}") } catch (e) { payload = null }
    root.filterText = payload && typeof payload.query === "string" ? payload.query.slice(0, 200) : ""
    root.selectedIndex = 0
    root.runQuery(root.filterText)
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() { root.opened = false }

  function dismiss() {
    root.opened = false
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "io.github.florinbaci.history")
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  // ---- search -------------------------------------------------------------

  function setFilter(next) {
    root.filterText = next
    debounce.restart()
  }

  function runQuery(q) {
    if (search.running) { root.pendingQuery = q; return }
    root.pendingQuery = null
    root.searching = true
    // The query is one argv element: never passed through a shell.
    search.command = [root.histBin, "--json", String(q).slice(0, 200)]
    search.running = true
  }

  function loadResults(raw, q) {
    root.searching = false
    var data = null
    try { data = JSON.parse(raw) } catch (e) { data = null }
    if (!data || typeof data !== "object") {
      root.errorText = "hist gave no answer"
      root.results = []
    } else if (!data.ok) {
      root.needsSetup = !!data.setup
      root.errorText = String(data.error || "unknown error").slice(0, 200)
      root.results = []
    } else {
      root.needsSetup = false
      root.errorText = ""
      var list = Array.isArray(data.results) ? data.results.slice(0, 60) : []
      list = list.filter(function(r) { return r && root.canOpen(r) })
      // Name the kinds of result when there are several.
      var group = function(r) { return r.kind === "work" ? "work" : r.kind === "app" ? "apps" : r.kind === "file" ? "filesSection" : "web" }
      var mixed = list.some(function(r) { return group(r) !== group(list[0]) })
      for (var i = 0; i < list.length; i++)
        list[i].section = mixed && (i === 0 || group(list[i - 1]) !== group(list[i])) ? group(list[i]) : ""
      root.results = list
      root.showingRecent = !!data.recent
      root.warningText = String(data.warning || "").slice(0, 200)
    }
    root.shownQuery = q
    root.selectedIndex = 0
    resultList.positionViewAtBeginning()
    if (root.pendingQuery !== null) root.runQuery(root.pendingQuery)
  }

  // Web pages, folders and files (absolute paths), installed apps and Obsidian notes. Nothing else.
  function canOpen(r) {
    if (typeof r.url !== "string") return false
    if (r.kind === "app") return /^app:[\w.@-]+$/.test(r.url) || r.url.indexOf("obsidian://open?path=") === 0 || r.url.charAt(0) === "/"
    return r.kind === "work" || r.kind === "file" ? r.url.charAt(0) === "/" : /^https?:\/\//.test(r.url)
  }

  function select(delta) {
    var n = root.results.length
    if (n === 0) return
    pointerGate.reset()
    root.selectedIndex = Math.max(0, Math.min(n - 1, root.selectedIndex + delta))
    resultList.positionViewAtIndex(root.selectedIndex, ListView.Contain)
  }

  function runInstaller() {
    root.dismiss()
    Quickshell.execDetached(["xdg-terminal-exec", "--title=History setup", root.installer])
  }

  // inFolder (Ctrl+Enter, Ctrl+click): a file opens its folder instead.
  function activateIndex(index, inFolder) {
    if (index < 0 || index >= root.results.length) return
    if (!root.canOpen(root.results[index])) return
    var url = root.results[index].url
    // Launch first: dismiss() unloads this panel, and its functions with it.
    if (inFolder && root.results[index].kind === "file") root.revealFile(url)
    else Quickshell.execDetached(url.indexOf("app:") === 0 ? ["gtk-launch", url.slice(4)] : ["xdg-open", url])
    root.dismiss()
  }

  // Files (Folio) opens the folder with the file selected, ready to drag.
  // Not FileManager1 over D-Bus: Dolphin can own that name and open on another workspace.
  function revealFile(path) {
    var dir = path.substring(0, path.lastIndexOf("/")) || "/"
    Quickshell.execDetached(["sh", "-c", "if command -v folio >/dev/null; then exec folio \"$1\"; else exec xdg-open \"$2\"; fi",
                             "show-in-folder", path, dir])
  }

  function glyph(kind) {
    if (kind === "work") return "\u{F024B}"
    if (kind === "app") return "\u{F08C6}"
    if (kind === "file") return "\u{F0214}"
    if (kind === "youtube") return "\u{F05C3}"
    if (kind === "artifact") return "\u{F0C8C}"
    return "\u{F059F}"
  }

  function subtitle(r) {
    var parts = []
    if (r.kind === "work") {
      parts.push(String(r.where || r.url))
      if (r.app) parts.push(r.app)
      if (r.matched) parts.push(r.matched)
      else if (r.count) parts.push(strings.tn("files", r.count).arg(Commons.I18n.formatNumber(r.count)))
    } else if (r.kind === "file") {
      parts.push(String(r.where || ""))
      if (r.snippet) parts.push("“" + String(r.snippet) + "”")
    } else if (r.kind === "app") {
      if (r.app) parts.push(r.app)
    } else if (r.channel) parts.push(r.channel)
    else if (r.host) parts.push(r.host)
    var d = Date.fromLocaleString(Qt.locale("C"), String(r.day || ""), "yyyy-MM-dd")
    parts.push(isNaN(d) ? String(r.day || "") : d.toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), "d MMM yyyy"))
    return parts.join("  ·  ")
  }

  // Paste: text only, one line (newlines and tabs become spaces), at most 300 characters.
  Process {
    id: pasteReader
    command: ["wl-paste", "--no-newline", "--type", "text"]
    stdout: StdioCollector {
      onStreamFinished: {
        var t = String(this.text || "").replace(/[\u0000-\u001f\u007f]+/g, " ").replace(/\s+/g, " ")
        if (!root.filterText) t = t.replace(/^\s+/, "")
        if (t.trim()) root.setFilter((root.filterText + t).slice(0, 300))
      }
    }
  }

  Timer {
    id: debounce
    interval: 180
    onTriggered: root.runQuery(root.filterText)
  }

  Process {
    id: search
    stdout: StdioCollector {
      onStreamFinished: root.loadResults(this.text, search.command[2] || "")
    }
  }

  PointerMoveGate {
    id: pointerGate
    referenceItem: card
  }

  OverlayWindow {
    id: panel
    shown: root.opened
    WlrLayershell.namespace: "omarchy-history"

    Rectangle { anchors.fill: parent; color: root.scrim }
    MouseArea { anchors.fill: parent; onClicked: root.dismiss() }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: root.cardHeight
      radius: root.cornerRadius
      anchors.centerIn: parent
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      MouseArea { anchors.fill: parent; onClicked: {} }

      Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true
        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) {
            if (root.filterText) root.setFilter("")
            else root.dismiss()
            event.accepted = true
          } else if (Util.editsFilter(event, root.filterText)) {
            root.setFilter(Util.editedFilter(event, root.filterText))
            event.accepted = true
          } else if (event.key === Qt.Key_Up || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
            root.select(-1); event.accepted = true
          } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
            root.select(1); event.accepted = true
          } else if (event.key === Qt.Key_PageUp) {
            root.select(-8); event.accepted = true
          } else if (event.key === Qt.Key_PageDown) {
            root.select(8); event.accepted = true
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (root.needsSetup) root.runInstaller()
            else root.activateIndex(root.selectedIndex, !!(event.modifiers & Qt.ControlModifier))
            event.accepted = true
          } else if ((event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier) && !(event.modifiers & (Qt.AltModifier | Qt.MetaModifier)))
                     || (event.key === Qt.Key_Insert && (event.modifiers & Qt.ShiftModifier))) {
            if (!pasteReader.running) pasteReader.running = true   // Ctrl+V, Ctrl+Shift+V, Shift+Insert
            event.accepted = true
          } else if (event.text && event.text.length === 1 && event.text.charCodeAt(0) >= 32 && event.text.charCodeAt(0) !== 127) {
            root.setFilter(root.filterText + event.text); event.accepted = true
          }
        }
      }

      Column {
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: Style.spacing.md

        // Search line
        Row {
          width: parent.width
          height: root.headerHeight
          spacing: Style.space(12)
          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            text: "\u{F02DA}"
            color: root.foreground
            opacity: 0.7
            font.family: root.fontFamily
            font.pixelSize: Style.font.heading
          }
          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - Style.space(48)
            text: root.filterText || strings.t("search")
            color: root.foreground
            opacity: root.filterText ? 1 : 0.58
            font.family: root.fontFamily
            font.pixelSize: Style.font.heading
            elide: Text.ElideLeft
          }
        }

        // What the list is: recent, N matches, or searching
        Text {
          id: listLabel
          textFormat: Text.PlainText
          width: parent.width
          opacity: root.errorText !== "" ? 0 : root.warningText !== "" ? 1 : 0.55
          elide: Text.ElideRight
          text: root.warningText !== "" ? strings.t("partial").arg(root.warningText)
                : root.searching && root.results.length === 0 ? strings.t("searching")
                : root.showingRecent ? strings.t("recent")
                : strings.tn("results", root.results.length).arg(Commons.I18n.formatNumber(root.results.length))
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        Item {
          width: parent.width
          height: parent.height - root.headerHeight - listLabel.height - footer.height - Style.spacing.md * 3

          ListView {
            id: resultList
            anchors.fill: parent
            model: root.results
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            visible: root.errorText === ""

            delegate: Item {
              id: entry
              required property int index
              required property var modelData
              readonly property bool hasCursor: index === root.selectedIndex
              readonly property string section: modelData.section || ""
              width: resultList.width
              height: root.rowHeight + (section ? sectionLabel.height : 0)

              Text {
                id: sectionLabel
                textFormat: Text.PlainText
                visible: entry.section !== ""
                width: parent.width
                height: Style.font.bodySmall + Style.space(18)
                leftPadding: Style.space(12)
                bottomPadding: Style.space(4)
                verticalAlignment: Text.AlignBottom
                text: entry.section ? strings.t(entry.section) : ""
                color: root.foreground
                opacity: 0.7
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: true
              }

              Rectangle {
              id: row
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              height: root.rowHeight
              radius: root.cornerRadius
              color: entry.hasCursor ? root.selectedBackground : "transparent"

              Text {
                id: icon
                textFormat: Text.PlainText
                anchors.left: parent.left
                anchors.leftMargin: Style.space(12)
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(28)
                text: entry.modelData.kind === "file" && entry.modelData.folder ? root.glyph("work") : root.glyph(entry.modelData.kind)
                color: entry.hasCursor ? root.selectedText : root.foreground
                opacity: entry.modelData.kind === "web" ? 0.55 : 0.9
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
              }
              Column {
                anchors.left: icon.right
                anchors.leftMargin: Style.space(10)
                anchors.right: fileActions.visible ? fileActions.left : parent.right
                anchors.rightMargin: Style.space(12)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)
                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: String(entry.modelData.title || entry.modelData.url)
                  color: entry.hasCursor ? root.selectedText : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  elide: Text.ElideRight
                }
                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: root.subtitle(entry.modelData)
                  color: entry.hasCursor ? root.selectedText : root.foreground
                  opacity: 0.6
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                }
              }
              MouseArea {
                id: mouseArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPositionChanged: function(mouse) {
                  if (!pointerGate.moved(mouseArea, mouse)) return
                  root.selectedIndex = entry.index
                }
                onClicked: function(mouse) { root.activateIndex(entry.index, !!(mouse.modifiers & Qt.ControlModifier)) }
              }
              // Files: Open / Show in folder, on the row under the cursor.
              Row {
                id: fileActions
                visible: entry.modelData.kind === "file" && entry.hasCursor
                anchors.right: parent.right
                anchors.rightMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(6)
                Button {
                  text: strings.t("open")
                  iconText: "\u{F03CC}"
                  bordered: true
                  foreground: root.selectedText
                  onClicked: root.activateIndex(entry.index, false)
                }
                Button {
                  text: strings.t("showInFolder")
                  iconText: "\u{F0770}"
                  bordered: true
                  foreground: root.selectedText
                  onClicked: root.activateIndex(entry.index, true)
                }
              }
              }
            }
          }

          // Nothing found (search ran fine)
          Column {
            anchors.centerIn: parent
            width: parent.width - 2 * root.contentMargin
            spacing: Style.space(8)
            visible: root.errorText === "" && !root.searching && root.results.length === 0 && root.shownQuery !== ""
            Text {
              textFormat: Text.PlainText
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: strings.t("noMatches").arg(root.shownQuery)
              color: root.foreground
              opacity: 0.75
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              elide: Text.ElideRight
            }
            Text {
              textFormat: Text.PlainText
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WordWrap
              text: strings.t("noMatchesHint")
              color: root.foreground
              opacity: 0.55
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          // Can't search: say what and what to do (not "nothing found")
          Column {
            anchors.centerIn: parent
            width: parent.width - 2 * root.contentMargin
            spacing: Style.space(8)
            visible: root.errorText !== ""
            Text {
              textFormat: Text.PlainText
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: "\u{F1640}"
              color: Commons.Color.urgent !== undefined ? Commons.Color.urgent : root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.displayLarge
            }
            Text {
              textFormat: Text.PlainText
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: root.needsSetup ? strings.t("setupTitle") : strings.t("errorTitle")
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }
            Text {
              textFormat: Text.PlainText
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WordWrap
              text: root.needsSetup ? strings.t("setupHint") : root.errorText + "\n" + strings.t("errorHint")
              color: root.foreground
              opacity: 0.7
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }
        }

        Text {
          id: footer
          textFormat: Text.PlainText
          width: parent.width
          horizontalAlignment: Text.AlignRight
          text: root.needsSetup ? strings.t("footerSetup")
                : root.results.length > 0 && root.results[root.selectedIndex] && root.results[root.selectedIndex].kind === "work" ? strings.t("footerWork")
                : root.results.length > 0 && root.results[root.selectedIndex] && root.results[root.selectedIndex].kind === "file" ? strings.t("footerFile")
                : strings.t("footer")
          color: root.foreground
          opacity: 0.4
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }
}
