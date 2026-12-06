// Run: node tests/model.test.mjs
// Loads Model.js the way QML does (minus the .pragma line) and checks the
// parsing, the untrusted-text sanitizing, and the polling schedule.
import { readFileSync } from "node:fs"
import vm from "node:vm"
import assert from "node:assert/strict"

const src = readFileSync(new URL("../Model.js", import.meta.url), "utf8").replace(/^\.pragma.*$/m, "")
const M = {}
vm.runInNewContext(src + "\nthis.M = { plain, validTeam, teamUrl, scheduleUrl, score, parseEvent, parseTeam, parseSchedule, pollMs, dayOffset, TEAMS, teamOptions, intervalOptions }", M)
const { plain, validTeam, teamUrl, parseEvent, parseTeam, parseSchedule, pollMs, TEAMS, teamOptions, intervalOptions } = M.M

let passed = 0
function test(name, fn) { fn(); passed++; console.log("ok", name) }

function event(o = {}) {
  return {
    id: o.id || "1", date: o.date || "2026-12-05T02:30Z",
    competitions: [{
      status: { type: { state: o.state || "pre", name: o.statusName || "STATUS_SCHEDULED", shortDetail: o.detail || "12/4 - 9:30 PM EST" } },
      venue: { fullName: o.venue || "American Airlines Center" },
      broadcasts: o.broadcasts || [{ media: { shortName: "Prime Video" } }],
      competitors: [
        { homeAway: "home", team: { abbreviation: "DAL", displayName: o.oppName || "Dallas Mavericks" }, score: o.oppScore, winner: o.oppWin },
        { homeAway: "away", team: { abbreviation: "SA", displayName: "San Antonio Spurs" }, score: o.usScore, winner: o.usWin }
      ]
    }]
  }
}

test("markup-shaped input is neutralized", () => {
  const evil = '<img src="https://example.invalid/tracker">Mavs'
  assert.equal(plain(evil).includes("<"), false)
  assert.equal(plain(evil).includes(">"), false)
  assert.equal(plain("<b>bold</b> &amp;"), "bbold/b amp;")
  const g = parseEvent(event({ oppName: evil, venue: "<script>x</script>", detail: "<i>Q3</i>",
                               broadcasts: [{ media: { shortName: "<a href=x>TV</a>" } }] }), "SA")
  for (const s of [g.oppName, g.venue, g.detail, ...g.broadcasts]) {
    assert.ok(!/[<>&]/.test(s), "markup survived: " + s)
  }
})

test("percent signs cannot steer .arg() chains", () => {
  assert.equal(plain("Q%2 5:00"), "Q2 5:00")
})

test("strings are bounded and control characters dropped", () => {
  assert.ok(plain("x".repeat(500)).length <= 64)
  assert.equal(plain("a\u0000b\nc"), "abc")
})

test("team ids are validated before building URLs", () => {
  assert.ok(validTeam("sa"))
  assert.ok(!validTeam("sa/../x"))
  assert.ok(!validTeam("SA"))
  assert.ok(!validTeam("sa; rm -rf"))
  assert.equal(teamUrl("../x"), "")
  assert.equal(teamUrl("sa"), "https://site.api.espn.com/apis/site/v2/sports/basketball/nba/teams/sa")
})

test("scheduled away game parses from our side", () => {
  const g = parseEvent(event(), "SA")
  assert.equal(g.home, false)
  assert.equal(g.oppAbbr, "DAL")
  assert.equal(g.state, "pre")
  assert.deepEqual([...g.broadcasts], ["Prime Video"])
})

test("final scores in either shape, and the winner", () => {
  const g = parseEvent(event({ state: "post", usScore: { value: 112, displayValue: "112" }, oppScore: "104", usWin: true, oppWin: false }), "SA")
  assert.equal(g.usScore, 112)
  assert.equal(g.oppScore, 104)
  assert.equal(g.won, true)
  const l = parseEvent(event({ state: "post", usScore: "99", oppScore: "101" }), "SA")
  assert.equal(l.won, false)
})

test("junk events are rejected", () => {
  assert.equal(parseEvent(null, "SA"), null)
  assert.equal(parseEvent({ date: "nope", competitions: [] }, "SA"), null)
  assert.equal(parseEvent(event(), "LAL"), null)
})

test("team endpoint", () => {
  const t = parseTeam({ team: { abbreviation: "SA", displayName: "San Antonio Spurs", record: { items: [{ summary: "18-5" }] }, nextEvent: [event()] } })
  assert.equal(t.abbr, "SA")
  assert.equal(t.record, "18-5")
  assert.equal(t.next.oppAbbr, "DAL")
  assert.equal(parseTeam({ team: { abbreviation: "<x>" } }), null)
})

test("schedule picks last result and upcoming games", () => {
  const now = Date.parse("2026-12-06T00:00Z")
  const s = parseSchedule({ events: [
    event({ id: "a", date: "2026-12-01T01:00Z", state: "post", usScore: "100", oppScore: "90" }),
    event({ id: "b", date: "2026-12-03T01:00Z", state: "post", usScore: "80", oppScore: "90" }),
    event({ id: "c", date: "2026-12-08T01:00Z" }),
    event({ id: "d", date: "2026-12-10T01:00Z" })
  ] }, "SA", now, 4)
  assert.equal(s.last.id, "b")
  assert.equal(s.last.won, false)
  assert.deepEqual([...s.upcoming.map(g => g.id)], ["c", "d"])
})

test("polls every minute in-game, wakes for tip-off, otherwise idles", () => {
  const t = Date.parse("2026-12-05T02:30Z")
  assert.equal(pollMs({ state: "in", time: t }, t + 600000, 30), 60000)
  assert.equal(pollMs({ state: "pre", time: t }, t - 5 * 60000, 30), 60000)
  assert.equal(pollMs({ state: "pre", time: t }, t - 20 * 60000, 30), 10 * 60000)
  assert.equal(pollMs({ state: "pre", time: t }, t - 5 * 86400000, 30), 30 * 60000)
  assert.equal(pollMs(null, t, 30), 30 * 60000)
})

test("team list has all 30 teams, valid and unique", () => {
  assert.equal(TEAMS.length, 30)
  assert.equal(new Set(TEAMS.map(t => t[0])).size, 30)
  for (const [abbr, name] of TEAMS) {
    assert.ok(validTeam(abbr), abbr)
    assert.equal(plain(name), name)
  }
})

test("team options keep a hand-set team, and drop invalid ones", () => {
  assert.equal(teamOptions("sa").length, 30)
  assert.equal(teamOptions("sa").find(o => o.value === "sa").label, "San Antonio Spurs")
  const extra = teamOptions("xyz")
  assert.equal(extra.length, 31)
  assert.deepEqual({ ...extra[30] }, { value: "xyz", label: "XYZ" })
  assert.equal(teamOptions("<b>").length, 30)
})

test("interval options include a hand-set value in range", () => {
  assert.deepEqual([...intervalOptions(30)], [5, 10, 15, 30, 60, 120, 240])
  assert.deepEqual([...intervalOptions(45)], [5, 10, 15, 30, 45, 60, 120, 240])
  assert.deepEqual([...intervalOptions(999)], [5, 10, 15, 30, 60, 120, 240])
  assert.deepEqual([...intervalOptions("junk")], [5, 10, 15, 30, 60, 120, 240])
})

console.log(`\n${passed} passed`)
