import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// GameTime: when the team plays next, the live score while it plays, and the
// last result. Left click opens the schedule card, middle click refreshes.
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

  readonly property var game: info ? info.next : null
  readonly property bool live: !!game && game.state === "in"
  readonly property int pollInterval: Model.pollMs(game, now, refreshMinutes)
  readonly property var locale: Qt.locale(Commons.I18n.formatLocale)

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function close() { popupOpen = false }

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
      else root.popupOpen = !root.popupOpen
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
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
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

      // Who makes it, and where the code lives.
      Row {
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
