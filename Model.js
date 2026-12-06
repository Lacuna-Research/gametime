.pragma library

// Pure helpers for the GameTime widget: parse ESPN's public NBA endpoints into
// small, bounded objects the QML binds to. Everything that comes off the
// network is untrusted, so every string is capped and stripped of markup
// before it reaches a Text or a WidgetButton label.

var MAX_TEXT = 64
var MAX_EVENTS = 120
var MAX_BROADCASTS = 4
var BASE = "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/teams/"

// Plain, bounded text: no control characters, no angle brackets or
// ampersands (so an AutoText sink can never see markup), no % (so a
// translated string's .arg() chain cannot be steered), capped in length.
function plain(value, max) {
  if (value === undefined || value === null) return ""
  var s = String(value)
  s = s.replace(/[\u0000-\u001f\u007f<>&%]/g, "")
  s = s.replace(/\s+/g, " ").trim()
  var cap = max || MAX_TEXT
  if (s.length > cap) s = s.slice(0, cap - 1) + "…"
  return s
}

// A team id as ESPN spells it in the URL: "sa", "lal", "gs".
function validTeam(value) {
  return /^[a-z0-9]{1,6}$/.test(String(value || ""))
}

function teamUrl(team) {
  return validTeam(team) ? BASE + team : ""
}

function scheduleUrl(team) {
  return validTeam(team) ? BASE + team + "/schedule" : ""
}

// Scores arrive as "104", 104, or { value: 104, displayValue: "104" }.
function score(raw) {
  if (raw === undefined || raw === null || raw === "") return null
  var v = typeof raw === "object" ? (raw.value !== undefined ? raw.value : raw.displayValue) : raw
  var n = Math.round(Number(v))
  if (!isFinite(n) || n < 0 || n > 999) return null
  return n
}

function abbr(value) {
  // Validate the raw value rather than repairing it: "<x>" is not "X".
  var s = String(value === undefined || value === null ? "" : value).toUpperCase()
  return /^[A-Z0-9]{1,6}$/.test(s) ? s : ""
}

// One game from either endpoint, seen from our team's side.
function parseEvent(ev, mine) {
  if (!ev || typeof ev !== "object") return null
  var comp = ev.competitions && ev.competitions[0]
  if (!comp || !comp.competitors || comp.competitors.length !== 2) return null

  var time = Date.parse(ev.date)
  if (!isFinite(time)) return null

  var me = abbr(mine)
  var us = null, them = null
  for (var i = 0; i < 2; i++) {
    var c = comp.competitors[i]
    if (!c || !c.team) return null
    if (abbr(c.team.abbreviation) === me) us = c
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
  var won = null
  if (state === "post") {
    if (us.winner === true || them.winner === false) won = true
    else if (us.winner === false || them.winner === true) won = false
    else if (usScore !== null && themScore !== null) won = usScore > themScore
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
    venue: comp.venue ? plain(comp.venue.fullName, 48) : "",
    broadcasts: broadcasts
  }
}

// /teams/<id>: who we are, our record, and the next (or current) game.
function parseTeam(json) {
  if (!json || !json.team) return null
  var t = json.team
  var me = abbr(t.abbreviation)
  if (!me) return null
  var record = ""
  if (t.record && t.record.items && t.record.items[0])
    record = plain(t.record.items[0].summary, 12)
  if (!/^\d{1,3}-\d{1,3}$/.test(record)) record = ""
  var next = null
  if (t.nextEvent && t.nextEvent.length) next = parseEvent(t.nextEvent[0], me)
  return {
    name: plain(t.displayName, 40),
    abbr: me,
    record: record,
    standing: plain(t.standingSummary, 40),
    next: next
  }
}

// /teams/<id>/schedule: the last finished game and the next few after `after`.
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
  if (game.state === "post" && now - game.time < 4 * 3600000) return 5 * 60000
  // Wake up for tip-off rather than sleeping through it.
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

// Every NBA team, as [ESPN abbreviation, name], sorted by name: the Settings
// tab's team list. Team names are proper nouns and stay untranslated.
var TEAMS = [
  ["atl", "Atlanta Hawks"],
  ["bos", "Boston Celtics"],
  ["bkn", "Brooklyn Nets"],
  ["cha", "Charlotte Hornets"],
  ["chi", "Chicago Bulls"],
  ["cle", "Cleveland Cavaliers"],
  ["dal", "Dallas Mavericks"],
  ["den", "Denver Nuggets"],
  ["det", "Detroit Pistons"],
  ["gs", "Golden State Warriors"],
  ["hou", "Houston Rockets"],
  ["ind", "Indiana Pacers"],
  ["lac", "LA Clippers"],
  ["lal", "Los Angeles Lakers"],
  ["mem", "Memphis Grizzlies"],
  ["mia", "Miami Heat"],
  ["mil", "Milwaukee Bucks"],
  ["min", "Minnesota Timberwolves"],
  ["no", "New Orleans Pelicans"],
  ["ny", "New York Knicks"],
  ["okc", "Oklahoma City Thunder"],
  ["orl", "Orlando Magic"],
  ["phi", "Philadelphia 76ers"],
  ["phx", "Phoenix Suns"],
  ["por", "Portland Trail Blazers"],
  ["sac", "Sacramento Kings"],
  ["sa", "San Antonio Spurs"],
  ["tor", "Toronto Raptors"],
  ["utah", "Utah Jazz"],
  ["wsh", "Washington Wizards"]
]

// Dropdown options for the team list. A team set by hand that isn't in the
// list (ESPN renames one) is kept as an extra option so it still shows.
function teamOptions(current) {
  var out = TEAMS.map(function(t) { return { value: t[0], label: t[1] } })
  if (validTeam(current) && !TEAMS.some(function(t) { return t[0] === current }))
    out.push({ value: current, label: current.toUpperCase() })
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
