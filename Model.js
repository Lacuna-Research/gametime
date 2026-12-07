.pragma library
.import "Teams.js" as Teams

// Pure helpers for the GameTime widget: the leagues and their teams, and
// parsing ESPN's public scoreboard endpoints into small, bounded objects the
// QML binds to. Everything that comes off the network is untrusted, so every
// string is capped and stripped of markup before it reaches a Text or a
// WidgetButton label.

var MAX_TEXT = 64
var MAX_EVENTS = 200
var MAX_BROADCASTS = 4
var BASE = "https://site.api.espn.com/apis/site/v2/sports/"

// The leagues, in the order the Settings tab lists them. `path` is ESPN's
// sport/league; college leagues pick a conference first, and key teams by
// ESPN id rather than abbreviation. Glyphs are Material Design Nerd Font icons.
var LEAGUES = [
  { id: "nfl", path: "football/nfl", glyph: "\u{F025D}", college: false, teams: Teams.NFL },
  { id: "nba", path: "basketball/nba", glyph: "\u{F0806}", college: false, teams: Teams.NBA },
  { id: "mlb", path: "baseball/mlb", glyph: "\u{F0852}", college: false, teams: Teams.MLB },
  { id: "nhl", path: "hockey/nhl", glyph: "\u{F0879}", college: false, teams: Teams.NHL },
  { id: "ncaaf", path: "football/college-football", glyph: "\u{F025D}", college: true, teams: Teams.NCAAF },
  { id: "cbb", path: "basketball/mens-college-basketball", glyph: "\u{F0806}", college: true, teams: Teams.CBB }
]

function league(id) {
  for (var i = 0; i < LEAGUES.length; i++) if (LEAGUES[i].id === id) return LEAGUES[i]
  return null
}

function validLeague(id) {
  return league(id) !== null
}

// Plain, bounded text: no control characters, no angle brackets (so an
// AutoText sink never sees a tag, and without a tag Qt never treats text as
// rich, so a bare & is harmless: "Texas A&M"), no % (so a translated
// string's .arg() chain cannot be steered), capped in length.
function plain(value, max) {
  if (value === undefined || value === null) return ""
  var s = String(value)
  s = s.replace(/[\u0000-\u001f\u007f<>%]/g, "")
  s = s.replace(/\s+/g, " ").trim()
  var cap = max || MAX_TEXT
  if (s.length > cap) s = s.slice(0, cap - 1) + "…"
  return s
}

// A team as ESPN takes it in a URL: an abbreviation ("sa", "kc") for pro
// leagues, a numeric id ("245") for college.
function validTeam(value) {
  return /^[a-z0-9]{1,6}$/.test(String(value || ""))
}

function teamUrl(leagueId, team) {
  var l = league(leagueId)
  return l && validTeam(team) ? BASE + l.path + "/teams/" + team : ""
}

function scheduleUrl(leagueId, team) {
  var l = league(leagueId)
  return l && validTeam(team) ? BASE + l.path + "/teams/" + team + "/schedule" : ""
}

// --- team lists for the Settings tab --------------------------------------

// College conferences, by name, in list order.
function conferences(leagueId) {
  var l = league(leagueId)
  if (!l || !l.college) return []
  return l.teams.map(function(c) { return c[0] })
}

// The conference a college team plays in, or "".
function conferenceOf(leagueId, team) {
  var l = league(leagueId)
  if (!l || !l.college) return ""
  for (var i = 0; i < l.teams.length; i++)
    for (var j = 0; j < l.teams[i][1].length; j++)
      if (l.teams[i][1][j][0] === team) return l.teams[i][0]
  return ""
}

// [key, name] pairs for a pro league, or for one college conference.
function teamList(leagueId, conference) {
  var l = league(leagueId)
  if (!l) return []
  if (!l.college) return l.teams
  for (var i = 0; i < l.teams.length; i++) if (l.teams[i][0] === conference) return l.teams[i][1]
  return []
}

function teamName(leagueId, team) {
  var l = league(leagueId)
  if (!l) return ""
  var lists = l.college ? l.teams.map(function(c) { return c[1] }) : [l.teams]
  for (var i = 0; i < lists.length; i++)
    for (var j = 0; j < lists[i].length; j++)
      if (lists[i][j][0] === team) return lists[i][j][1]
  return ""
}

// Dropdown options for the team list. `placeholder` is the label of an empty
// first row, shown while no team (or one from another conference) is picked.
// A team set by hand that isn't in the list is kept so the dropdown shows it.
function teamOptions(leagueId, conference, current, placeholder) {
  var out = teamList(leagueId, conference).map(function(t) { return { value: t[0], label: t[1] } })
  var listed = out.some(function(o) { return o.value === current })
  var l = league(leagueId)
  if (!listed && l && !l.college && validTeam(current)) {
    out.push({ value: current, label: current.toUpperCase() })
    listed = true
  }
  if (!listed) out.unshift({ value: "", label: placeholder || "" })
  return out
}

// The background-check intervals offered in Settings, with the current one
// added if it was set by hand to something else (5–240).
var INTERVALS = [5, 10, 15, 30, 60, 120, 240]

function intervalOptions(current) {
  var list = INTERVALS.slice()
  var n = parseInt(current, 10)
  if (isFinite(n) && n >= 5 && n <= 240 && list.indexOf(n) < 0) {
    list.push(n)
    list.sort(function(a, b) { return a - b })
  }
  return list
}

// --- parsing --------------------------------------------------------------

// Scores arrive as "104", 104, or { value: 104, displayValue: "104" }.
function score(raw) {
  if (raw === undefined || raw === null || raw === "") return null
  var v = typeof raw === "object" ? (raw.value !== undefined ? raw.value : raw.displayValue) : raw
  var n = Math.round(Number(v))
  if (!isFinite(n) || n < 0 || n > 999) return null
  return n
}

// A team abbreviation for display: "SA", "TA&M", "M-OH". Validated, not
// repaired: "<x>" is not "X".
function abbr(value) {
  var s = String(value === undefined || value === null ? "" : value).toUpperCase()
  return /^[A-Z0-9&-]{1,8}$/.test(s) ? s : ""
}

// ESPN's numeric team id.
function teamId(value) {
  var s = String(value === undefined || value === null ? "" : value)
  return /^[0-9]{1,8}$/.test(s) ? s : ""
}

// { id, abbr } for an ESPN team object: how a game finds our side.
function teamRef(team) {
  return team ? { id: teamId(team.id), abbr: abbr(team.abbreviation) } : { id: "", abbr: "" }
}

// Is this competitor us? By ESPN id when we know it, else by abbreviation.
function isUs(team, mine) {
  if (!team || !mine) return false
  if (mine.id && teamId(team.id) === mine.id) return true
  return !mine.id && !!mine.abbr && abbr(team.abbreviation) === mine.abbr
}

// One game from either endpoint, seen from our team's side. `mine` is
// { id, abbr } from parseTeam.
function parseEvent(ev, mine) {
  if (!ev || typeof ev !== "object") return null
  var comp = ev.competitions && ev.competitions[0]
  if (!comp || !comp.competitors || comp.competitors.length !== 2) return null

  var time = Date.parse(ev.date)
  if (!isFinite(time)) return null

  var us = null, them = null
  for (var i = 0; i < 2; i++) {
    var c = comp.competitors[i]
    if (!c || !c.team) return null
    if (!us && isUs(c.team, mine)) us = c
    else them = c
  }
  if (!us || !them) return null

  var type = comp.status && comp.status.type ? comp.status.type : {}
  var state = String(type.state || "pre")
  if (state !== "pre" && state !== "in" && state !== "post") state = "pre"

  var broadcasts = []
  var list = comp.broadcasts || []
  for (var b = 0; b < list.length && broadcasts.length < MAX_BROADCASTS; b++) {
    var name = list[b] && list[b].media ? plain(list[b].media.shortName, 24) : ""
    if (!name && list[b] && list[b].names) name = plain(list[b].names[0], 24)
    if (name && broadcasts.indexOf(name) < 0) broadcasts.push(name)
  }

  var usScore = score(us.score)
  var themScore = score(them.score)
  var won = null, tied = false
  if (state === "post") {
    if (us.winner === true || them.winner === false) won = true
    else if (us.winner === false || them.winner === true) won = false
    else if (usScore !== null && themScore !== null) {
      if (usScore === themScore) tied = true
      else won = usScore > themScore
    }
  }

  return {
    id: plain(ev.id, 16),
    time: time,
    state: state,
    postponed: /POSTPONED|CANCELED|SUSPENDED/.test(String(type.name || "")),
    detail: plain(type.shortDetail || type.detail, 32),
    home: us.homeAway === "home",
    usAbbr: abbr(us.team.abbreviation),
    oppAbbr: abbr(them.team.abbreviation),
    oppName: plain(them.team.displayName || them.team.shortDisplayName, 40),
    usScore: usScore,
    oppScore: themScore,
    won: won,
    tied: tied,
    venue: comp.venue ? plain(comp.venue.fullName, 48) : "",
    broadcasts: broadcasts
  }
}

// /teams/<team>: who we are, our record, and the next (or current) game.
function parseTeam(json) {
  if (!json || !json.team) return null
  var t = json.team
  var mine = teamRef(t)
  if (!mine.id && !mine.abbr) return null
  var record = ""
  if (t.record && t.record.items && t.record.items[0])
    record = plain(t.record.items[0].summary, 12)
  // Wins-losses, with ties or overtime losses as a third number (NFL, NHL).
  if (!/^\d{1,3}-\d{1,3}(-\d{1,3})?$/.test(record)) record = ""
  var next = null
  if (t.nextEvent && t.nextEvent.length) next = parseEvent(t.nextEvent[0], mine)
  return {
    name: plain(t.displayName, 40),
    logo: logoUrl(t.logos),
    id: mine.id,
    abbr: mine.abbr,
    record: record,
    standing: plain(t.standingSummary, 40),
    next: next
  }
}

// /teams/<team>/schedule: the last finished game and the next few after `now`.
function parseSchedule(json, mine, now, count) {
  var out = { last: null, upcoming: [] }
  if (!json || !json.events || !json.events.length) return out
  var events = json.events.slice(0, MAX_EVENTS)
  var games = []
  for (var i = 0; i < events.length; i++) {
    var g = parseEvent(events[i], mine)
    if (g) games.push(g)
  }
  games.sort(function(a, b) { return a.time - b.time })
  for (var j = 0; j < games.length; j++) {
    var game = games[j]
    if (game.state === "post") out.last = game
    else if (game.state === "pre" && game.time > now && out.upcoming.length < (count || 4))
      out.upcoming.push(game)
  }
  return out
}

// How long until the widget should look again: every minute around a game,
// otherwise the user's interval.
function pollMs(game, now, idleMinutes) {
  var idle = Math.max(5, idleMinutes || 30) * 60000
  if (!game) return idle
  if (game.state === "in") return 60000
  if (game.state === "pre" && now >= game.time - 10 * 60000) return 60000
  if (game.state === "post" && now - game.time < 5 * 3600000) return 5 * 60000
  // Wake up for the start rather than sleeping through it.
  if (game.state === "pre") return Math.max(60000, Math.min(idle, game.time - 10 * 60000 - now))
  return idle
}

// 0 today, 1 tomorrow, else days apart, by local calendar date.
function dayOffset(time, now) {
  var a = new Date(time), b = new Date(now)
  var da = new Date(a.getFullYear(), a.getMonth(), a.getDate()).getTime()
  var db = new Date(b.getFullYear(), b.getMonth(), b.getDate()).getTime()
  return Math.round((da - db) / 86400000)
}

// --- team logo ------------------------------------------------------------

// A 128px PNG of the team's logo for notifications: ESPN's "dark" variant
// (drawn for dark backgrounds) when there is one, else the default, through
// ESPN's resizer. Only ESPN's own logo paths are accepted.
var LOGO_PATH = /^https:\/\/a\.espncdn\.com(\/i\/teamlogos\/[a-z]+\/500(-dark)?\/[a-z0-9]+\.png)$/

function logoUrl(logos) {
  if (!Array.isArray(logos)) return ""
  var best = ""
  for (var i = 0; i < logos.length && i < 40; i++) {
    var l = logos[i]
    if (!l || typeof l.href !== "string") continue
    var rel = Array.isArray(l.rel) ? l.rel : []
    if (rel.indexOf("scoreboard") >= 0) continue
    var m = LOGO_PATH.exec(l.href)
    if (!m) continue
    var url = "https://a.espncdn.com/combiner/i?img=" + m[1] + "&w=128&h=128"
    if (rel.indexOf("dark") >= 0) return url
    if (!best && rel.indexOf("default") >= 0) best = url
  }
  return best
}

// The cached logo's file name, one per league and team. fetch-logo.sh writes
// it into <cacheDir>/omarchy-gametime/logos/.
function logoName(leagueId, team) {
  if (!validLeague(leagueId) || !validTeam(team)) return ""
  return leagueId + "-" + team + ".png"
}

// Where a team's logo is cached.
function logoFile(cacheDir, leagueId, team) {
  var name = logoName(leagueId, team)
  if (!cacheDir || cacheDir.charAt(0) !== "/" || !name) return ""
  return cacheDir.replace(/\/+$/, "") + "/omarchy-gametime/logos/" + name
}

// --- notifications ----------------------------------------------------------

// Which notice a fresh look at the next game calls for: "start" once a game
// is ten minutes (or less) from starting, "final" when a game we saw in
// progress has ended, else "". `prev` is the game as last seen; `sent` holds
// the ids already announced ({ start, final }), so each goes out once.
function dueNotice(prev, game, now, sent) {
  if (!game || !game.id) return ""
  var done = sent || {}
  if (game.state === "pre" && !game.postponed && done.start !== game.id) {
    var until = game.time - now
    if (until <= 11 * 60000 && until > -15 * 60000) return "start"
  }
  if (game.state === "post" && done.final !== game.id && prev && prev.id === game.id && prev.state === "in")
    return "final"
  return ""
}

// --- this widget's entry in shell.json ---------------------------------------

// The bar's sections, in the order the bar draws them (Omarchy's BarModel).
var SECTIONS = ["left", "centerBegin", "center", "centerEnd", "right", "tray"]

// An entry as JSON with its keys sorted, minus its id: how a widget's
// settings compare with an entry in the layout.
function entryJson(value) {
  if (Array.isArray(value)) return "[" + value.map(entryJson).join(",") + "]"
  if (value && typeof value === "object") {
    return "{" + Object.keys(value).filter(function(k) { return k !== "id" }).sort().map(function(k) {
      return JSON.stringify(k) + ":" + entryJson(value[k])
    }).join(",") + "}"
  }
  var json = JSON.stringify(value)
  return json === undefined ? "null" : json
}

// Finds a widget's own entry in a bar layout: among the entries with its id,
// the ones whose settings equal its settings (`settingsJson`, from entryJson),
// and of those the `rank`-th in bar order, since identical copies can only be
// told apart by where they sit. Returns { section, index } or null.
function locateEntry(layout, id, settingsJson, rank) {
  if (!layout || typeof layout !== "object") return null
  var matches = []
  for (var s = 0; s < SECTIONS.length; s++) {
    var list = Array.isArray(layout[SECTIONS[s]]) ? layout[SECTIONS[s]] : []
    for (var i = 0; i < list.length; i++) {
      var e = list[i]
      var eid = typeof e === "string" ? e : (e && typeof e === "object" ? String(e.id || "") : "")
      if (eid !== id) continue
      if (entryJson(typeof e === "string" ? {} : e) === settingsJson) matches.push({ section: SECTIONS[s], index: i })
    }
  }
  if (!matches.length) return null
  return matches[Math.max(0, Math.min(matches.length - 1, rank || 0))]
}
