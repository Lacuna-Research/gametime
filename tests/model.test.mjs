// Run: node tests/model.test.mjs
// Loads Teams.js and Model.js the way QML does (minus the .pragma and .import
// lines) and checks the leagues and team lists, the parsing, the
// untrusted-text sanitizing, and the polling schedule.
import { readFileSync } from "node:fs"
import vm from "node:vm"
import assert from "node:assert/strict"

const read = f => readFileSync(new URL("../" + f, import.meta.url), "utf8").replace(/^\.(pragma|import).*$/gm, "")
const Teams = {}
vm.runInNewContext(read("Teams.js") + "\nthis.T = { NBA, NFL, MLB, NHL, NCAAF, CBB }", Teams)
const M = { Teams: Teams.T }
vm.runInNewContext(read("Model.js") + `
this.M = { LEAGUES, league, validLeague, plain, validTeam, teamUrl, scheduleUrl, conferences, conferenceOf,
           teamList, teamName, teamOptions, intervalOptions, score, abbr, parseEvent, parseTeam, parseSchedule,
           pollMs, dayOffset, logoUrl, logoName, logoFile, dueNotice, entryJson, locateEntry }`, M)
const { LEAGUES, validLeague, plain, validTeam, teamUrl, scheduleUrl, conferences, conferenceOf, teamList, teamName,
        teamOptions, intervalOptions, abbr, parseEvent, parseTeam, parseSchedule, pollMs,
        logoUrl, logoName, logoFile, dueNotice, entryJson, locateEntry } = M.M

let passed = 0
function test(name, fn) { fn(); passed++; console.log("ok", name) }

const SA = { id: "24", abbr: "SA" }

function event(o = {}) {
  return {
    id: o.id || "1", date: o.date || "2026-12-05T02:30Z",
    competitions: [{
      status: { type: { state: o.state || "pre", name: o.statusName || "STATUS_SCHEDULED", shortDetail: o.detail || "12/4 - 9:30 PM EST" } },
      venue: { fullName: o.venue || "American Airlines Center" },
      broadcasts: o.broadcasts || [{ media: { shortName: "Prime Video" } }],
      competitors: [
        { homeAway: "home", team: { id: "6", abbreviation: o.oppAbbr || "DAL", displayName: o.oppName || "Dallas Mavericks" }, score: o.oppScore, winner: o.oppWin },
        { homeAway: "away", team: { id: o.usId || "24", abbreviation: o.usAbbr || "SA", displayName: "San Antonio Spurs" }, score: o.usScore, winner: o.usWin }
      ]
    }]
  }
}

// --- sanitizing -------------------------------------------------------------

test("markup-shaped input is neutralized", () => {
  const evil = '<img src="https://example.invalid/tracker">Mavs'
  assert.equal(plain(evil).includes("<"), false)
  assert.equal(plain(evil).includes(">"), false)
  assert.equal(plain("<b>bold</b> &amp;"), "bbold/b &amp;")
  const g = parseEvent(event({ oppName: evil, venue: "<script>x</script>", detail: "<i>Q3</i>",
                               broadcasts: [{ media: { shortName: "<a href=x>TV</a>" } }] }), SA)
  for (const s of [g.oppName, g.venue, g.detail, ...g.broadcasts]) {
    assert.ok(!/[<>]/.test(s), "markup survived: " + s)
  }
})

test("a bare ampersand survives, for names like Texas A&M", () => {
  assert.equal(plain("Texas A&M Aggies"), "Texas A&M Aggies")
  assert.equal(abbr("TA&M"), "TA&M")
  assert.equal(abbr("M-OH"), "M-OH")
  assert.equal(abbr("<x>"), "")
  assert.equal(abbr("TOOLONGABBR"), "")
})

test("percent signs cannot steer .arg() chains", () => {
  assert.equal(plain("Q%2 5:00"), "Q2 5:00")
})

test("strings are bounded and control characters dropped", () => {
  assert.ok(plain("x".repeat(500)).length <= 64)
  assert.equal(plain("a\u0000b\nc"), "abc")
})

// --- leagues and URLs -------------------------------------------------------

test("six leagues, each with its ESPN path", () => {
  assert.deepEqual([...LEAGUES.map(l => l.id)], ["nfl", "nba", "mlb", "nhl", "ncaaf", "cbb"])
  assert.ok(validLeague("nhl"))
  assert.ok(!validLeague("xfl"))
  assert.ok(!validLeague(""))
})

test("teams and leagues are validated before building URLs", () => {
  assert.ok(validTeam("sa"))
  assert.ok(validTeam("245"))
  assert.ok(!validTeam("sa/../x"))
  assert.ok(!validTeam("SA"))
  assert.ok(!validTeam("sa; rm -rf"))
  assert.equal(teamUrl("nba", "../x"), "")
  assert.equal(teamUrl("../nba", "sa"), "")
  assert.equal(teamUrl("nba", "sa"), "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/teams/sa")
  assert.equal(teamUrl("nfl", "kc"), "https://site.api.espn.com/apis/site/v2/sports/football/nfl/teams/kc")
  assert.equal(scheduleUrl("ncaaf", "245"), "https://site.api.espn.com/apis/site/v2/sports/football/college-football/teams/245/schedule")
  assert.equal(scheduleUrl("cbb", "2509"), "https://site.api.espn.com/apis/site/v2/sports/basketball/mens-college-basketball/teams/2509/schedule")
})

// --- team lists -------------------------------------------------------------

test("pro team lists are complete, valid and unique", () => {
  const sizes = { nfl: 32, nba: 30, mlb: 30, nhl: 32 }
  for (const [id, n] of Object.entries(sizes)) {
    const list = teamList(id)
    assert.equal(list.length, n, id)
    assert.equal(new Set(list.map(t => t[0])).size, n, id + " keys unique")
    for (const [key, name] of list) {
      assert.ok(validTeam(key), id + " " + key)
      assert.equal(plain(name), name)
    }
  }
  assert.equal(teamName("nba", "sa"), "San Antonio Spurs")
  assert.equal(teamName("nfl", "kc"), "Kansas City Chiefs")
})

test("college lists go by conference, keyed by ESPN id", () => {
  for (const id of ["ncaaf", "cbb"]) {
    const confs = conferences(id)
    assert.ok(confs.length >= 20, id + " conferences")
    let total = 0
    for (const c of confs) {
      assert.equal(plain(c), c)
      const teams = teamList(id, c)
      assert.ok(teams.length > 0 && teams.length <= 20, c + " size " + teams.length)
      for (const [key, name] of teams) {
        assert.ok(/^[0-9]{1,6}$/.test(key), c + " " + key)
        assert.equal(plain(name), name)
      }
      total += teams.length
    }
    assert.ok(total > 200, id + " total " + total)
  }
  assert.equal(conferenceOf("ncaaf", "245"), "Southeastern Conference")
  assert.equal(teamName("ncaaf", "245"), "Texas A&M Aggies")
  assert.equal(conferenceOf("nba", "sa"), "")
  assert.deepEqual([...conferences("nba")], [])
})

test("team options: placeholder when nothing (or another conference) is picked", () => {
  const nba = teamOptions("nba", "", "sa", "Pick a team")
  assert.equal(nba.length, 30)
  assert.equal(nba.find(o => o.value === "sa").label, "San Antonio Spurs")
  const none = teamOptions("nfl", "", "", "Pick a team")
  assert.equal(none.length, 33)
  assert.deepEqual({ ...none[0] }, { value: "", label: "Pick a team" })
  const sec = teamOptions("ncaaf", "Southeastern Conference", "245", "Pick a team")
  assert.ok(sec.some(o => o.value === "245"))
  assert.notEqual(sec[0].value, "")
  const other = teamOptions("ncaaf", "Big Ten Conference", "245", "Pick a team")
  assert.equal(other[0].value, "")
})

test("team options keep a hand-set pro team, and drop invalid ones", () => {
  const extra = teamOptions("nba", "", "xyz", "Pick")
  assert.equal(extra.length, 31)
  assert.deepEqual({ ...extra[30] }, { value: "xyz", label: "XYZ" })
  assert.equal(teamOptions("nba", "", "<b>", "Pick")[0].value, "")
})

test("interval options include a hand-set value in range", () => {
  assert.deepEqual([...intervalOptions(30)], [5, 10, 15, 30, 60, 120, 240])
  assert.deepEqual([...intervalOptions(45)], [5, 10, 15, 30, 45, 60, 120, 240])
  assert.deepEqual([...intervalOptions(999)], [5, 10, 15, 30, 60, 120, 240])
  assert.deepEqual([...intervalOptions("junk")], [5, 10, 15, 30, 60, 120, 240])
})

// --- parsing ----------------------------------------------------------------

test("scheduled away game parses from our side", () => {
  const g = parseEvent(event(), SA)
  assert.equal(g.home, false)
  assert.equal(g.oppAbbr, "DAL")
  assert.equal(g.state, "pre")
  assert.deepEqual([...g.broadcasts], ["Prime Video"])
})

test("we are found by ESPN id, even with an unusual abbreviation", () => {
  const g = parseEvent(event({ usId: "245", usAbbr: "TA&M" }), { id: "245", abbr: "TA&M" })
  assert.equal(g.usAbbr, "TA&M")
  assert.equal(g.oppAbbr, "DAL")
  // Matching by id: a team with our abbreviation but another id is not us.
  assert.equal(parseEvent(event({ usId: "999" }), SA), null)
  // Without an id, the abbreviation still works.
  assert.ok(parseEvent(event(), { id: "", abbr: "SA" }))
})

test("final scores in either shape, the winner, and ties", () => {
  const g = parseEvent(event({ state: "post", usScore: { value: 112, displayValue: "112" }, oppScore: "104", usWin: true, oppWin: false }), SA)
  assert.equal(g.usScore, 112)
  assert.equal(g.oppScore, 104)
  assert.equal(g.won, true)
  const l = parseEvent(event({ state: "post", usScore: "99", oppScore: "101" }), SA)
  assert.equal(l.won, false)
  const t = parseEvent(event({ state: "post", usScore: "20", oppScore: "20" }), SA)
  assert.equal(t.won, null)
  assert.equal(t.tied, true)
})

test("junk events are rejected", () => {
  assert.equal(parseEvent(null, SA), null)
  assert.equal(parseEvent({ date: "nope", competitions: [] }, SA), null)
  assert.equal(parseEvent(event(), { id: "13", abbr: "LAL" }), null)
})

test("team endpoint", () => {
  const t = parseTeam({ team: { id: "24", abbreviation: "SA", displayName: "San Antonio Spurs", record: { items: [{ summary: "18-5" }] }, nextEvent: [event()] } })
  assert.equal(t.abbr, "SA")
  assert.equal(t.id, "24")
  assert.equal(t.record, "18-5")
  assert.equal(t.next.oppAbbr, "DAL")
  assert.equal(parseTeam({ team: { abbreviation: "<x>" } }), null)
  const nfl = parseTeam({ team: { id: "12", abbreviation: "KC", displayName: "Kansas City Chiefs", record: { items: [{ summary: "9-3-1" }] } } })
  assert.equal(nfl.record, "9-3-1")
  assert.equal(nfl.next, null)
})

test("schedule picks last result and upcoming games", () => {
  const now = Date.parse("2026-12-06T00:00Z")
  const s = parseSchedule({ events: [
    event({ id: "a", date: "2026-12-01T01:00Z", state: "post", usScore: "100", oppScore: "90" }),
    event({ id: "b", date: "2026-12-03T01:00Z", state: "post", usScore: "80", oppScore: "90" }),
    event({ id: "c", date: "2026-12-08T01:00Z" }),
    event({ id: "d", date: "2026-12-10T01:00Z" })
  ] }, SA, now, 4)
  assert.equal(s.last.id, "b")
  assert.equal(s.last.won, false)
  assert.deepEqual([...s.upcoming.map(g => g.id)], ["c", "d"])
  // MLB in the off-season: no events at all.
  assert.deepEqual({ ...parseSchedule({ events: null }, SA, now, 4), upcoming: [] }, { last: null, upcoming: [] })
})

test("polls every minute in-game, wakes for the start, otherwise idles", () => {
  const t = Date.parse("2026-12-05T02:30Z")
  assert.equal(pollMs({ state: "in", time: t }, t + 600000, 30), 60000)
  assert.equal(pollMs({ state: "pre", time: t }, t - 5 * 60000, 30), 60000)
  assert.equal(pollMs({ state: "pre", time: t }, t - 20 * 60000, 30), 10 * 60000)
  assert.equal(pollMs({ state: "pre", time: t }, t - 5 * 86400000, 30), 30 * 60000)
  assert.equal(pollMs({ state: "post", time: t }, t + 4 * 3600000, 30), 5 * 60000)
  assert.equal(pollMs(null, t, 30), 30 * 60000)
})

// --- logos ----------------------------------------------------------------

test("logo: the dark variant through ESPN's resizer, nothing from elsewhere", () => {
  const logos = [
    { href: "https://a.espncdn.com/i/teamlogos/nba/500/sa.png", rel: ["full", "default"] },
    { href: "https://a.espncdn.com/i/teamlogos/nba/500-dark/sa.png", rel: ["full", "dark"] },
    { href: "https://a.espncdn.com/i/teamlogos/nba/500-dark/scoreboard/sa.png", rel: ["full", "scoreboard", "dark"] }
  ]
  assert.equal(logoUrl(logos), "https://a.espncdn.com/combiner/i?img=/i/teamlogos/nba/500-dark/sa.png&w=128&h=128")
  assert.equal(logoUrl([logos[0]]), "https://a.espncdn.com/combiner/i?img=/i/teamlogos/nba/500/sa.png&w=128&h=128")
  assert.equal(logoUrl([{ href: "https://evil.example/i/teamlogos/nba/500-dark/sa.png", rel: ["dark"] }]), "")
  assert.equal(logoUrl([{ href: "https://a.espncdn.com/i/teamlogos/nba/500-dark/../../x.png", rel: ["dark"] }]), "")
  assert.equal(logoUrl([{ href: "https://a.espncdn.com/guid/abc/logos/primary_logo_white.png", rel: ["full"] }]), "")
  assert.equal(logoUrl(null), "")
  const t = parseTeam({ team: { id: "24", abbreviation: "SA", displayName: "San Antonio Spurs", logos } })
  assert.ok(t.logo.includes("500-dark/sa.png"))
})

test("logo cache path is built only from checked parts", () => {
  assert.equal(logoFile("/home/u/.cache", "nba", "sa"), "/home/u/.cache/omarchy-gametime/logos/nba-sa.png")
  assert.equal(logoFile("/home/u/.cache/", "ncaaf", "245"), "/home/u/.cache/omarchy-gametime/logos/ncaaf-245.png")
  assert.equal(logoFile("relative", "nba", "sa"), "")
  assert.equal(logoFile("/c", "../nba", "sa"), "")
  assert.equal(logoFile("/c", "nba", "../sa"), "")
})

test("logo name matches what fetch-logo.sh accepts", () => {
  assert.equal(logoName("nba", "sa"), "nba-sa.png")
  assert.equal(logoName("cbb", "2305"), "cbb-2305.png")
  assert.equal(logoName("nba", "../sa"), "")
  assert.equal(logoName("xfl", "sa"), "")
})

// --- notifications ----------------------------------------------------------

test("start notice: within ten minutes of the start, once", () => {
  const t = Date.parse("2026-12-09T02:30Z")
  const g = { id: "9", state: "pre", time: t }
  assert.equal(dueNotice(null, g, t - 10 * 60000, {}), "start")
  assert.equal(dueNotice(null, g, t - 30 * 60000, {}), "")
  assert.equal(dueNotice(null, g, t - 5 * 60000, { start: "9" }), "")
  assert.equal(dueNotice(null, { ...g, postponed: true }, t - 5 * 60000, {}), "")
  assert.equal(dueNotice(null, g, t + 60 * 60000, {}), "")
})

test("final notice: only for a game we saw in progress, once", () => {
  const live = { id: "9", state: "in", time: 0 }
  const done = { id: "9", state: "post", time: 0 }
  assert.equal(dueNotice(live, done, 0, {}), "final")
  assert.equal(dueNotice(live, done, 0, { final: "9" }), "")
  // Starting up after a game ended, or a different game: no notice.
  assert.equal(dueNotice(null, done, 0, {}), "")
  assert.equal(dueNotice({ id: "8", state: "in" }, done, 0, {}), "")
  assert.equal(dueNotice(live, null, 0, {}), "")
})

// --- this widget's entry in shell.json ---------------------------------------

test("entry JSON ignores key order and the id", () => {
  assert.equal(entryJson({ id: "x", team: "sa", league: "nba" }), entryJson({ league: "nba", team: "sa" }))
  assert.notEqual(entryJson({ team: "sa" }), entryJson({ team: "kc" }))
})

test("each copy finds its own entry", () => {
  const ID = "lacuna.gametime"
  const layout = {
    left: [{ id: "omarchy.menu" }],
    centerEnd: [{ id: "omarchy.weather" }, { id: ID, league: "nba", team: "sa" }, { id: ID, league: "nfl", team: "kc" }],
    right: [ID]
  }
  assert.deepEqual({ ...locateEntry(layout, ID, entryJson({ league: "nfl", team: "kc" }), 0) }, { section: "centerEnd", index: 2 })
  assert.deepEqual({ ...locateEntry(layout, ID, entryJson({ team: "sa", league: "nba" }), 0) }, { section: "centerEnd", index: 1 })
  // A bare-string entry has no settings.
  assert.deepEqual({ ...locateEntry(layout, ID, entryJson({}), 0) }, { section: "right", index: 0 })
  assert.equal(locateEntry(layout, ID, entryJson({ team: "lal" }), 0), null)
  assert.equal(locateEntry(null, ID, "{}", 0), null)
})

test("identical copies are told apart by bar order", () => {
  const ID = "lacuna.gametime"
  const same = { id: ID, league: "nhl", team: "dal" }
  const layout = { left: [{ ...same }], right: [{ id: "x" }, { ...same }] }
  const json = entryJson(same)
  assert.deepEqual({ ...locateEntry(layout, ID, json, 0) }, { section: "left", index: 0 })
  assert.deepEqual({ ...locateEntry(layout, ID, json, 1) }, { section: "right", index: 1 })
  assert.deepEqual({ ...locateEntry(layout, ID, json, 9) }, { section: "right", index: 1 })
})

console.log(`\n${passed} passed`)
