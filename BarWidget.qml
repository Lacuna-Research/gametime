import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// GameTime: when the team plays next (NFL, NBA, MLB, NHL, college football or
// men's college basketball), the live score while it plays, and the last
// result. Left click opens the card on Game Preview, right click on
// Settings, middle click refreshes.
BarWidget {
  id: root
  moduleName: "lacuna.gametime"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // Before leagues existed every install followed the NBA, and the default
  // team is still the Spurs; any other league starts with no team picked.
  readonly property string league: Model.validLeague(String(opt("league", "nba"))) ? String(opt("league", "nba")) : "nba"
  readonly property var leagueInfo: Model.league(league)
  readonly property string glyph: leagueInfo.glyph
  readonly property string team: String(opt("team", league === "nba" ? "sa" : "")).toLowerCase().trim()
  readonly property bool hasTeam: Model.validTeam(team)
  readonly property string requestKey: league + "/" + team
  property string conference: ""   // Settings tab's conference pick (college only)
  readonly property bool autoRefresh: opt("autoRefresh", true) !== false
  readonly property int refreshMinutes: Math.max(5, parseInt(opt("refreshMinutes", 30), 10) || 30)
  // Notifications need background checks: without them nothing looks at the
  // game when it starts or ends.
  readonly property bool notifyWanted: opt("notify", false) === true
  readonly property bool notifyOn: notifyWanted && autoRefresh
  readonly property string cacheDir: Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") ? Quickshell.env("HOME") + "/.cache" : "")

  property var info: null          // Model.parseTeam result
  property var schedule: null      // Model.parseSchedule result
  property bool failed: false
  property real now: Date.now()
  property real updatedAt: 0
  property real scheduleAt: 0
  property bool popupOpen: false
  property string tab: "preview"   // "preview" or "settings"
  property var sent: ({ start: "", final: "" })   // game ids already announced
  property string logoPath: ""     // the team's logo, once downloaded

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
  // With no team picked there is nothing to preview, so it opens Settings.
  function openTab(which) {
    if (!hasTeam) which = "settings"
    if (popupOpen && tab === which) { popupOpen = false; return }
    tab = which
    popupOpen = true
  }

  // Writes settings to this widget's entry in shell.json. Applied here first
  // so the card changes on the click itself; the write comes back through the
  // bar as the same values.
  function setOption(key, value) {
    var changes = {}
    changes[key] = value
    setOptions(changes)
  }

  // Changes made here, shown at once while they're written; each is dropped
  // when the bar hands the same value back (or after a few seconds).
  property var pending: ({})
  function opt(name, fallback) {
    return pending && pending.hasOwnProperty(name) ? pending[name] : setting(name, fallback)
  }
  onSettingsChanged: {
    if (Object.keys(pending).length === 0) return
    var left = {}, any = false
    for (var k in pending) {
      if (!settings || settings[k] !== pending[k]) { left[k] = pending[k]; any = true }
    }
    pending = any ? left : ({})
  }
  Timer {
    interval: 5000
    running: Object.keys(root.pending).length > 0
    onTriggered: root.pending = ({})
  }

  // Only this copy's entry changes, so two GameTime widgets can follow
  // different teams. Its entry is found in the bar's layout by its settings
  // (copies with identical settings by their order on the bar), then written
  // with `omarchy bar set ... --section ... --index ...`, one key at a time.
  property var lastPlace: null      // { section, index, json } of the last write
  property var writes: []           // argv lists waiting to run
  function setOptions(changes) {
    var json = Model.entryJson(root.settings || {})
    var at = Model.locateEntry(root.bar ? root.bar.layoutConfig : null, moduleName, json, siblingRank(json))
    // Right after a write the bar's copy of the layout may still be the old one.
    if (!at && lastPlace && lastPlace.json === json) at = lastPlace

    var next = {}
    for (var p in pending) next[p] = pending[p]
    for (var c in changes) next[c] = changes[c]
    pending = next

    if (!at) {
      console.warn("GameTime: couldn't find this widget on the bar; changing every GameTime widget")
      var entry = { id: moduleName }
      for (var k in root.settings) if (k !== "id") entry[k] = root.settings[k]
      for (var c2 in changes) entry[c2] = changes[c2]
      if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
        root.bar.shell.updateEntryInline(moduleName, entry)
      return
    }

    var after = {}
    for (var k2 in root.settings) if (k2 !== "id") after[k2] = root.settings[k2]
    var queue = writes.slice()
    for (var key in changes) {
      after[key] = changes[key]
      queue.push(["omarchy-bar", "set", moduleName, key, JSON.stringify(changes[key]), "--json",
                  "--section", at.section, "--index", String(at.index)])
    }
    lastPlace = { section: at.section, index: at.index, json: Model.entryJson(after) }
    writes = queue
    runWrites()
  }

  function runWrites() {
    if (writer.running || writes.length === 0) return
    writer.command = writes[0]
    writes = writes.slice(1)
    writer.running = true
  }

  Process {
    id: writer
    stderr: StdioCollector { id: writerErr; waitForEnd: true }
    onExited: function(code) {
      if (code !== 0) console.warn("GameTime: saving a setting failed: " + String(writerErr.text || "").trim())
      root.runWrites()
    }
  }

  // Where this copy stands among copies on the same bar with the same
  // settings: 0 for the first, in drawing order.
  function siblingRank(json) {
    var all = root.bar && typeof root.bar.moduleWidgets === "function" ? root.bar.moduleWidgets(moduleName) : []
    var mine = root.QsWindow.window
    var same = all.filter(function(w) {
      return w && w.QsWindow && w.QsWindow.window === mine && Model.entryJson(w.settings || {}) === json
    })
    if (same.indexOf(root) < 0) return 0
    var vertical = root.bar && root.bar.vertical
    function pos(w) { var p = w.mapToItem(null, 0, 0); return vertical ? p.y : p.x }
    same.sort(function(a, b) { return pos(a) - pos(b) })
    if (!vertical && Commons.I18n.rightToLeft) same.reverse()
    return same.indexOf(root)
  }

  // --- notifications ----------------------------------------------------

  // Looks at a fresh copy of the next game and sends whatever notice is due.
  // When several copies follow the same team (or one per monitor), only the
  // first of them sends.
  function checkNotices(prev, game) {
    if (!notifyOn || !info) return
    var due = Model.dueNotice(prev, game, Date.now(), sent)
    if (!due) return
    var next = { start: sent.start, final: sent.final }
    next[due] = game.id
    sent = next
    var copies = root.bar && typeof root.bar.moduleWidgets === "function" ? root.bar.moduleWidgets(moduleName) : [root]
    for (var i = 0; i < copies.length; i++) {
      var w = copies[i]
      if (w && w.notifyOn && w.requestKey === requestKey) { if (w !== root) return; break }
    }
    var title = info.name + " " + matchup(game, true)
    var body = due === "start"
      ? strings.t("notify.start").arg(timeText(game.time))
        + (game.broadcasts.length ? " · " + strings.t("popup.watch").arg(game.broadcasts.join(", ")) : "")
      : strings.t("notify.final").arg(resultText(game))
    var argv = ["omarchy-notification-send", "--app-name", "GameTime", "-g", glyph]
    if (logoPath) argv = argv.concat(["--image", logoPath])
    Util.execArgv(argv.concat([title, body]))
  }

  function fetchLogo() {
    if (!notifyOn || !info || !info.logo || logoPath || logoProc.running) return
    var file = Model.logoFile(cacheDir, league, team)
    if (!file) return
    logoProc.file = file
    logoProc.key = requestKey
    logoProc.command = ["bash", fetchLogoScript, cacheDir, Model.logoName(league, team), info.logo]
    logoProc.running = true
  }

  readonly property string fetchLogoScript:
    decodeURIComponent(Qt.resolvedUrl("fetch-logo.sh").toString().replace(/^file:\/\//, ""))

  // The notification goes out without a logo when this fails.
  Process {
    id: logoProc
    property string file: ""
    property string key: ""
    stderr: StdioCollector { id: logoErr; waitForEnd: true }
    onExited: function(code) {
      if (code !== 0) console.warn("GameTime: " + String(logoErr.text || "").trim())
      else if (key === root.requestKey) root.logoPath = file
    }
  }

  onNotifyOnChanged: fetchLogo()

  // Each request remembers which league/team it was for; a reply for a team
  // that's no longer picked is dropped and the current one fetched instead.
  function refresh() {
    now = Date.now()
    if (!hasTeam || teamProc.running) return
    teamProc.key = requestKey
    teamProc.command = ["curl", "-fsS", "--max-time", "10", "--max-filesize", "1000000",
                        "-A", "omarchy-gametime", Model.teamUrl(league, team)]
    teamProc.running = true
  }

  function refreshSchedule() {
    if (!hasTeam || scheduleProc.running) return
    scheduleProc.key = requestKey
    scheduleProc.command = ["curl", "-fsS", "--max-time", "15", "--max-filesize", "4000000",
                            "-A", "omarchy-gametime", Model.scheduleUrl(league, team)]
    scheduleProc.running = true
  }

  // The Settings tab's conference follows the picked team, unless the user
  // has just picked another conference to choose a team from.
  function syncConference() {
    var c = Model.conferenceOf(league, team)
    if (c) conference = c
    else if (Model.conferences(league).indexOf(conference) < 0) conference = ""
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
    // A weekday alone only makes sense within the coming week (the off-season
    // can put the next game months away).
    if (offset < 0 || offset > 6) return root.locale.toString(new Date(t), "d MMM")
    return strings.t("when.day").arg(root.locale.toString(new Date(t), "ddd")).arg(timeText(t))
  }

  function matchup(g, full) {
    var opp = full && g.oppName ? g.oppName : g.oppAbbr
    return strings.t(g.home ? "matchup.home" : "matchup.away").arg(opp)
  }

  function resultText(g) {
    return strings.t(g.tied ? "result.tie" : g.won ? "result.win" : "result.loss")
      .arg(Commons.I18n.formatNumber(g.usScore)).arg(Commons.I18n.formatNumber(g.oppScore))
  }

  function barText() {
    if (!hasTeam) return glyph + " " + strings.t("bar.pick")
    if (!info) return glyph
    var g = game
    if (!g) return glyph + " " + strings.t("bar.none")
    if (g.state === "in")
      return glyph + " " + strings.t("bar.live")
        .arg(g.usAbbr).arg(Commons.I18n.formatNumber(g.usScore || 0))
        .arg(Commons.I18n.formatNumber(g.oppScore || 0)).arg(g.oppAbbr).arg(g.detail)
    if (g.state === "post" && (g.won !== null || g.tied) && g.usScore !== null && g.oppScore !== null)
      return glyph + " " + strings.t(g.tied ? "bar.tie" : g.won ? "bar.win" : "bar.loss")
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
    property string key: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (teamProc.key !== root.requestKey) { Qt.callLater(root.refresh); return }
        var parsed = null
        try { parsed = Model.parseTeam(JSON.parse(String(text || ""))) } catch (e) { parsed = null }
        if (parsed) {
          var prev = root.info ? root.info.next : null
          root.info = parsed
          root.checkNotices(prev, parsed.next)
          root.fetchLogo()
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
    property string key: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (scheduleProc.key !== root.requestKey) {
          if (root.popupOpen) Qt.callLater(root.refreshSchedule)
          return
        }
        try {
          var json = JSON.parse(String(text || ""))
          var mine = root.info ? { id: root.info.id, abbr: root.info.abbr } : Model.teamRef(json.team)
          root.schedule = Model.parseSchedule(json, mine, Date.now(), 4)
          root.scheduleAt = Date.now()
        } catch (e) {
          root.failed = true
        }
      }
    }
  }

  onRequestKeyChanged: {
    info = null; schedule = null; failed = false; updatedAt = 0; scheduleAt = 0; logoPath = ""
    syncConference()
    refresh()
    if (popupOpen) refreshSchedule()
  }
  Component.onCompleted: { syncConference(); refresh() }

  // Only polls when background refresh is on: every minute around a game,
  // otherwise every refreshMinutes, and wakes for tip-off.
  Timer {
    id: pollTimer
    interval: root.pollInterval
    running: root.autoRefresh && root.hasTeam
    repeat: true
    onTriggered: root.refresh()
  }

  onPopupOpenChanged: {
    if (!popupOpen) return
    syncConference()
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
    readonly property var openList: leagueDropdown.popupOpen ? leagueDropdown
      : conferenceDropdown.popupOpen ? conferenceDropdown
      : teamDropdown.popupOpen ? teamDropdown
      : intervalDropdown.popupOpen ? intervalDropdown : null
    readonly property real listRoom: {
      var d = openList
      if (!d) return 0
      var rows = Math.min(d.options.length, 8)
      var listHeight = rows * Style.spacing.popupRowHeight + Math.max(0, rows - 1) * Style.spacing.labelGap + Style.space(16)
      var bottom = d.mapToItem(column, 0, d.height).y
      return Math.max(0, listHeight - (column.implicitHeight - bottom))
    }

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
        text: root.info ? root.info.name
          : root.hasTeam ? (Model.teamName(root.league, root.team) || strings.t("bar.loading"))
          : strings.t("popup.pick")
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

        Heading { topPadding: 0; text: strings.t("settings.league") }
        Dropdown {
          id: leagueDropdown
          width: parent.width
          showLabel: false
          label: strings.t("settings.league")
          options: Model.LEAGUES.map(function(l) { return { value: l.id, label: strings.t("league." + l.id) } })
          value: root.league
          onChanged: function(v) {
            if (!Model.validLeague(v) || v === root.league) return
            root.conference = ""
            root.setOptions({ league: v, team: "" })
            // Straight on to the next pick.
            Qt.callLater(function() {
              if (root.leagueInfo.college) conferenceDropdown.open()
              else teamDropdown.open()
            })
          }
        }

        Heading { visible: root.leagueInfo.college; text: strings.t("settings.conference") }
        Dropdown {
          id: conferenceDropdown
          visible: root.leagueInfo.college
          width: parent.width
          showLabel: false
          label: strings.t("settings.conference")
          options: (root.conference === "" ? [{ value: "", label: strings.t("settings.pickConference") }] : [])
            .concat(Model.conferences(root.league).map(function(c) { return { value: c, label: c } }))
          value: root.conference
          onChanged: function(v) {
            if (v === "" || v === root.conference) return
            root.conference = v
            Qt.callLater(function() { teamDropdown.open() })
          }
        }

        Heading { visible: teamDropdown.visible; text: strings.t("settings.team") }
        Dropdown {
          id: teamDropdown
          visible: !root.leagueInfo.college || root.conference !== ""
          width: parent.width
          showLabel: false
          label: strings.t("settings.team")
          options: Model.teamOptions(root.league, root.conference, root.team, strings.t("settings.pickTeam"))
          value: options.length && options[0].value === "" ? "" : root.team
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

          Item {
            width: parent.width
            height: notifyText.implicitHeight + Style.space(16)
            opacity: root.autoRefresh ? 1 : 0.4
            Column {
              id: notifyText
              anchors.left: parent.left
              anchors.right: notifySwitch.left
              anchors.rightMargin: Style.space(12)
              anchors.verticalCenter: parent.verticalCenter
              Label { text: strings.t("settings.notify") }
              Label {
                text: strings.t(root.autoRefresh ? "settings.notify.description" : "settings.notify.needsChecks")
                font.pixelSize: Style.font.caption
                opacity: 0.6
              }
            }
            ToggleSwitch {
              id: notifySwitch
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              interactive: root.autoRefresh
              checked: root.notifyOn
              onToggled: root.setOption("notify", !root.notifyWanted)
            }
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
