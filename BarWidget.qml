import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// GameTime: when the team plays next, the live score while it plays, and the
// last result. Left click opens the card on Game Preview, right click on
// Settings, middle click refreshes.
BarWidget {
  id: root
  moduleName: "lacuna.gametime"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string glyph: "󰠆"
  readonly property string team: String(setting("team", "sa")).toLowerCase().trim()
  readonly property bool autoRefresh: setting("autoRefresh", true) !== false
  readonly property int refreshMinutes: Math.max(5, parseInt(setting("refreshMinutes", 30), 10) || 30)

  property var info: null          // Model.parseTeam result
  property var schedule: null      // Model.parseSchedule result
  property bool failed: false
  property real now: Date.now()
  property real updatedAt: 0
  property real scheduleAt: 0
  property bool popupOpen: false
  property string tab: "preview"   // "preview" or "settings"

  readonly property var game: info ? info.next : null
  readonly property bool live: !!game && game.state === "in"
  readonly property int pollInterval: Model.pollMs(game, now, refreshMinutes)
  readonly property var locale: Qt.locale(Commons.I18n.formatLocale)

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function close() { popupOpen = false }

  // `omarchy-shell shell summon lacuna.gametime` (an Omarchy menu entry, say)
  // opens the card on Settings.
  readonly property bool opened: popupOpen
  function open() { tab = "settings"; popupOpen = true }

  // Opens the card on `which`, or closes it if it's already showing that tab.
  function openTab(which) {
    if (popupOpen && tab === which) { popupOpen = false; return }
    tab = which
    popupOpen = true
  }

  // Writes one setting to this widget's entry in shell.json. Applied here
  // first so the card changes on the click itself; the write comes back
  // through the bar as the same value.
  function setOption(key, value) {
    var entry = { id: moduleName }
    for (var k in root.settings) if (k !== "id") entry[k] = root.settings[k]
    entry[key] = value
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(moduleName, entry)
  }

  function refresh() {
    now = Date.now()
    if (!Model.validTeam(team) || teamProc.running) return
    teamProc.command = ["curl", "-fsS", "--max-time", "10", "--max-filesize", "1000000",
                        "-A", "omarchy-gametime", Model.teamUrl(team)]
    teamProc.running = true
  }

  function refreshSchedule() {
    if (!Model.validTeam(team) || scheduleProc.running) return
    scheduleProc.command = ["curl", "-fsS", "--max-time", "15", "--max-filesize", "4000000",
                            "-A", "omarchy-gametime", Model.scheduleUrl(team)]
    scheduleProc.running = true
  }

  // --- formatting -------------------------------------------------------

  // Qt's locale time puts a narrow no-break space before AM/PM (U+202F). The
  // bar font lacks it, so it falls back to a font with taller metrics, which
  // grows the line box and lifts the whole label above the clock's baseline.
  function timeText(t) {
    return new Date(t).toLocaleTimeString(root.locale, Locale.ShortFormat).replace(/[  ]/g, " ")
  }

  function whenText(t) {
    var offset = Model.dayOffset(t, root.now)
    if (offset === 0) return strings.t("when.today").arg(timeText(t))
    if (offset === 1) return strings.t("when.tomorrow").arg(timeText(t))
    return strings.t("when.day").arg(root.locale.toString(new Date(t), "ddd")).arg(timeText(t))
  }

  function matchup(g, full) {
    var opp = full && g.oppName ? g.oppName : g.oppAbbr
    return strings.t(g.home ? "matchup.home" : "matchup.away").arg(opp)
  }

  function resultText(g) {
    return strings.t(g.won ? "result.win" : "result.loss")
      .arg(Commons.I18n.formatNumber(g.usScore)).arg(Commons.I18n.formatNumber(g.oppScore))
  }

  function barText() {
    if (!Model.validTeam(team)) return glyph
    if (!info) return glyph
    var g = game
    if (!g) return glyph + " " + strings.t("bar.none")
    if (g.state === "in")
      return glyph + " " + strings.t("bar.live")
        .arg(g.usAbbr).arg(Commons.I18n.formatNumber(g.usScore || 0))
        .arg(Commons.I18n.formatNumber(g.oppScore || 0)).arg(g.oppAbbr).arg(g.detail)
    if (g.state === "post" && g.won !== null && g.usScore !== null && g.oppScore !== null)
      return glyph + " " + strings.t(g.won ? "bar.win" : "bar.loss")
        .arg(Commons.I18n.formatNumber(g.usScore)).arg(Commons.I18n.formatNumber(g.oppScore))
        .arg(matchup(g, false))
    if (g.postponed) return glyph + " " + strings.t("bar.pre").arg(matchup(g, false)).arg(strings.t("popup.postponed"))
    return glyph + " " + strings.t("bar.pre").arg(matchup(g, false)).arg(whenText(g.time))
  }

  function headline(g) {
    if (!g) return ""
    if (g.state === "in") return strings.t("popup.live")
    if (g.state === "post") return strings.t("popup.final")
    if (g.postponed) return strings.t("popup.postponed")
    return strings.t("popup.next")
  }

  // --- data -------------------------------------------------------------

  Process {
    id: teamProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = null
        try { parsed = Model.parseTeam(JSON.parse(String(text || ""))) } catch (e) { parsed = null }
        if (parsed) {
          root.info = parsed
          root.failed = false
          root.updatedAt = Date.now()
        } else {
          root.failed = true
        }
        root.now = Date.now()
      }
    }
  }

  Process {
    id: scheduleProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var json = JSON.parse(String(text || ""))
          var mine = root.info ? root.info.abbr : (json.team ? json.team.abbreviation : "")
          root.schedule = Model.parseSchedule(json, mine, Date.now(), 4)
          root.scheduleAt = Date.now()
        } catch (e) {
          root.failed = true
        }
      }
    }
  }

  onTeamChanged: { info = null; schedule = null; scheduleAt = 0; refresh() }
  Component.onCompleted: refresh()

  // Only polls when background refresh is on: every minute around a game,
  // otherwise every refreshMinutes, and wakes for tip-off.
  Timer {
    id: pollTimer
    interval: root.pollInterval
    running: root.autoRefresh && Model.validTeam(root.team)
    repeat: true
    onTriggered: root.refresh()
  }

  onPopupOpenChanged: {
    if (!popupOpen) return
    now = Date.now()
    if (!autoRefresh || now - updatedAt > 60000) refresh()
    if (!schedule || now - scheduleAt > 10 * 60000) refreshSchedule()
  }

  // --- bar --------------------------------------------------------------

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barText()
    active: root.live
    tooltipText: root.info && !root.popupOpen ? strings.t("tooltip").arg(root.info.name) : ""
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.MiddleButton) { root.refresh(); if (root.popupOpen) root.refreshSchedule() }
      else root.openTab(mouseButton === Qt.RightButton ? "settings" : "preview")
    }
  }

  // --- popup ------------------------------------------------------------

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    wrapMode: Text.Wrap
    width: parent ? parent.width : implicitWidth
  }

  component Heading: Label {
    font.pixelSize: Style.font.caption
    font.bold: true
    opacity: 0.6
    topPadding: Style.space(6)
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(300))
    // The team list opens inside the card's window, so the card grows while
    // it's open to give the list room below the dropdown.
    contentHeight: popup.fittedContentHeight(column.implicitHeight + listRoom)
    readonly property real listRoom: teamDropdown.popupOpen
      ? Math.max(0, Style.spacing.popupRowHeight * 8 + Style.spacing.labelGap * 7 + Style.space(16)
                    - teamBelow.implicitHeight - footer.implicitHeight - column.spacing * 2)
      : 0

    Column {
      id: column
      width: parent.width
      spacing: Style.space(4)

      ButtonGroup {
        id: tabs
        anchors.horizontalCenter: parent.horizontalCenter
        bottomPadding: Style.space(6)
        focusable: false
        options: [
          { value: "preview", label: strings.t("tab.preview") },
          { value: "settings", label: strings.t("tab.settings") }
        ]
        value: root.tab
        foreground: Commons.Color.popups.text
        background: Commons.Color.popups.background
        onChanged: function(v) { root.tab = v }
      }

      // ---- Game Preview
      Column {
        id: previewTab
        visible: root.tab === "preview"
        width: parent.width
        spacing: Style.space(4)

      Label {
        text: root.info ? root.info.name : strings.t("bar.loading")
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }
      Label {
        visible: !!root.info && root.info.record !== ""
        text: root.info ? strings.t("popup.record").arg(root.info.record)
                          + (root.info.standing ? " · " + root.info.standing : "") : ""
        opacity: 0.7
      }

      Label {
        visible: root.failed && !root.info
        text: strings.t("popup.error")
      }

      // Next / live / just-finished game
      Heading { visible: !!root.game; text: root.headline(root.game) }
      Label {
        visible: !!root.game
        font.pixelSize: Style.font.subtitle
        text: !root.game ? ""
          : root.game.state === "pre" ? root.matchup(root.game, true)
          : root.game.usAbbr + " " + Commons.I18n.formatNumber(root.game.usScore || 0) + " – "
            + Commons.I18n.formatNumber(root.game.oppScore || 0) + " " + root.game.oppAbbr
      }
      Label {
        visible: !!root.game
        text: !root.game ? ""
          : root.game.state === "in" ? root.game.detail
          : root.game.state === "post" ? root.matchup(root.game, true)
          : new Date(root.game.time).toLocaleDateString(root.locale, Locale.LongFormat) + " · " + root.timeText(root.game.time)
      }
      Label {
        visible: !!root.game && root.game.venue !== ""
        text: root.game ? root.game.venue : ""
        opacity: 0.7
      }
      Label {
        visible: !!root.game && root.game.broadcasts.length > 0 && root.game.state !== "post"
        text: root.game ? strings.t("popup.watch").arg(root.game.broadcasts.join(", ")) : ""
        opacity: 0.7
      }
      Label {
        visible: !!root.info && !root.game
        text: strings.t("popup.none")
      }

      // Coming up
      Heading {
        readonly property var rows: root.schedule ? root.schedule.upcoming.filter(function(g) { return !root.game || g.id !== root.game.id }) : []
        id: upcomingHeading
        visible: rows.length > 0
        text: strings.t("popup.upcoming")
      }
      Repeater {
        model: upcomingHeading.rows
        delegate: Item {
          required property var modelData
          width: column.width
          height: when.implicitHeight
          Label {
            id: opp
            width: implicitWidth
            anchors.left: parent.left
            text: root.matchup(modelData, false)
          }
          Label {
            id: when
            width: implicitWidth
            anchors.right: parent.right
            opacity: 0.7
            text: root.locale.toString(new Date(modelData.time), "ddd d MMM") + " · " + root.timeText(modelData.time)
          }
        }
      }

      // Last result (unless the bar's game already is it)
      Heading {
        readonly property var last: root.schedule && root.schedule.last
          && !(root.game && root.game.id === root.schedule.last.id) ? root.schedule.last : null
        id: lastHeading
        visible: !!last
        text: strings.t("popup.last")
      }
      Item {
        visible: !!lastHeading.last
        width: column.width
        height: visible ? lastWhen.implicitHeight : 0
        Label {
          width: implicitWidth
          anchors.left: parent.left
          text: lastHeading.last && lastHeading.last.usScore !== null
            ? root.resultText(lastHeading.last) + " " + root.matchup(lastHeading.last, false)
            : (lastHeading.last ? root.matchup(lastHeading.last, false) : "")
        }
        Label {
          id: lastWhen
          width: implicitWidth
          anchors.right: parent.right
          opacity: 0.7
          text: lastHeading.last ? root.locale.toString(new Date(lastHeading.last.time), "ddd d MMM") : ""
        }
      }

      Label {
        visible: root.updatedAt > 0
        topPadding: Style.space(6)
        font.pixelSize: Style.font.caption
        opacity: 0.5
        text: strings.t("popup.updated").arg(root.timeText(root.updatedAt))
      }
      }

      // ---- Settings
      Column {
        id: settingsTab
        visible: root.tab === "settings"
        width: parent.width
        spacing: Style.space(4)

        Heading { topPadding: 0; text: strings.t("settings.team") }
        Dropdown {
          id: teamDropdown
          width: parent.width
          showLabel: false
          label: strings.t("settings.team")
          options: Model.teamOptions(root.team)
          value: root.team
          onChanged: function(v) { if (Model.validTeam(v) && v !== root.team) root.setOption("team", v) }
        }

        Column {
          id: teamBelow
          width: parent.width
          spacing: Style.space(4)

          Item {
            width: parent.width
            height: autoText.implicitHeight + Style.space(16)
            Column {
              id: autoText
              anchors.left: parent.left
              anchors.right: autoSwitch.left
              anchors.rightMargin: Style.space(12)
              anchors.verticalCenter: parent.verticalCenter
              Label { text: strings.t("settings.autoRefresh") }
              Label {
                text: strings.t("settings.autoRefresh.description")
                font.pixelSize: Style.font.caption
                opacity: 0.6
              }
            }
            ToggleSwitch {
              id: autoSwitch
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              checked: root.autoRefresh
              onToggled: root.setOption("autoRefresh", !root.autoRefresh)
            }
          }

          Item {
            width: parent.width
            height: Math.max(intervalLabel.implicitHeight, intervalDropdown.implicitHeight)
            opacity: root.autoRefresh ? 1 : 0.4
            enabled: root.autoRefresh
            Label {
              id: intervalLabel
              anchors.left: parent.left
              anchors.right: intervalDropdown.left
              anchors.rightMargin: Style.space(12)
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("settings.interval")
            }
            Dropdown {
              id: intervalDropdown
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(120)
              showLabel: false
              label: strings.t("settings.interval")
              options: Model.intervalOptions(root.refreshMinutes).map(function(n) {
                return { value: String(n), label: strings.tn("settings.minutes", n).arg(Commons.I18n.formatNumber(n)) }
              })
              value: String(root.refreshMinutes)
              onChanged: function(v) { root.setOption("refreshMinutes", parseInt(v, 10)) }
            }
          }

          Label {
            topPadding: Style.space(4)
            font.pixelSize: Style.font.caption
            opacity: 0.5
            text: strings.t("settings.note")
          }
        }
      }

      // Who makes it, and where the code lives.
      Row {
        id: footer
        anchors.horizontalCenter: parent.horizontalCenter
        topPadding: Style.space(6)
        spacing: Style.space(14)

        Repeater {
          model: [
            { label: strings.t("link.website"), url: "https://lacunaresearch.com" },
            { label: strings.t("link.github"), url: "https://github.com/Lacuna-Research/gametime" }
          ]

          Text {
            required property var modelData
            textFormat: Text.PlainText
            text: modelData.label
            color: linkMouse.containsMouse ? Commons.Color.accent : Commons.Color.popups.text
            opacity: linkMouse.containsMouse ? 1 : 0.6
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.underline: linkMouse.containsMouse

            MouseArea {
              id: linkMouse
              anchors.fill: parent
              anchors.margins: -Style.space(4)
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                Qt.openUrlExternally(modelData.url)
                root.close()
              }
            }
          }
        }
      }
    }
  }
}
