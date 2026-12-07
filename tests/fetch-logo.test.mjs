// Run: node tests/fetch-logo.test.mjs
// Runs fetch-logo.sh in throwaway folders, with a fake curl on PATH that
// writes a chosen body, and checks that a logo lands only inside the cache.
import { spawnSync } from "node:child_process"
import { chmodSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, statSync,
         symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"
import assert from "node:assert/strict"

const SCRIPT = fileURLToPath(new URL("../fetch-logo.sh", import.meta.url))
const URL_OK = "https://a.espncdn.com/combiner/i?img=/i/teamlogos/nba/500-dark/sa.png&w=128&h=128"
const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.from("logo")])

let passed = 0
function test(name, fn) { fn(); passed++; console.log("ok", name) }

// A fresh folder with a fake curl, a body file for it to serve and a cache dir.
function sandbox() {
  const root = mkdtempSync(join(tmpdir(), "gametime-logo-"))
  const bin = join(root, "bin")
  mkdirSync(bin)
  writeFileSync(join(bin, "curl"), `#!/usr/bin/env bash
set -euo pipefail
echo called >> "$FAKE_CURL_LOG"
out=""
while [[ $# -gt 0 ]]; do
  if [[ $1 == -o ]]; then out=$2; shift; fi
  shift
done
[[ \${FAKE_CURL_EXIT:-0} -eq 0 ]] || exit "$FAKE_CURL_EXIT"
cat "$FAKE_CURL_BODY" > "$out"
`)
  chmodSync(join(bin, "curl"), 0o755)
  const body = join(root, "body")
  writeFileSync(body, PNG)
  const cache = join(root, "cache")
  mkdirSync(cache)
  return { root, bin, body, cache, log: join(root, "curl.log"), logos: join(cache, "omarchy-gametime", "logos") }
}

function run(s, args, env = {}) {
  return spawnSync("bash", [SCRIPT, ...args], {
    encoding: "utf8",
    env: { PATH: `${s.bin}:${process.env.PATH}`, HOME: s.root, FAKE_CURL_BODY: s.body, FAKE_CURL_LOG: s.log, ...env },
  })
}

const curlCalls = s => existsSync(s.log) ? readFileSync(s.log, "utf8").trim().split("\n").length : 0

test("downloads a PNG into private cache folders and prints its path", () => {
  const s = sandbox()
  const r = run(s, [s.cache, "nba-sa.png", URL_OK])
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, join(s.logos, "nba-sa.png") + "\n")
  assert.deepEqual(readFileSync(join(s.logos, "nba-sa.png")), PNG)
  assert.equal(statSync(s.logos).mode & 0o777, 0o700)
  assert.equal(statSync(join(s.cache, "omarchy-gametime")).mode & 0o777, 0o700)
  assert.deepEqual(readdirSync(s.logos), ["nba-sa.png"])
})

test("replaces a symlink at the logo's name instead of writing through it", () => {
  const s = sandbox()
  mkdirSync(s.logos, { recursive: true, mode: 0o700 })
  const victim = join(s.root, "victim")
  writeFileSync(victim, "keep me")
  symlinkSync(victim, join(s.logos, "nba-sa.png"))
  const r = run(s, [s.cache, "nba-sa.png", URL_OK])
  assert.equal(r.status, 0, r.stderr)
  assert.equal(readFileSync(victim, "utf8"), "keep me")
  assert.equal(lstatSync(join(s.logos, "nba-sa.png")).isSymbolicLink(), false)
  assert.deepEqual(readFileSync(join(s.logos, "nba-sa.png")), PNG)
})

test("refuses a symlinked logos folder without downloading", () => {
  const s = sandbox()
  const elsewhere = join(s.root, "elsewhere")
  mkdirSync(elsewhere)
  mkdirSync(join(s.cache, "omarchy-gametime"), { mode: 0o700 })
  symlinkSync(elsewhere, s.logos)
  const r = run(s, [s.cache, "nba-sa.png", URL_OK])
  assert.notEqual(r.status, 0)
  assert.match(r.stderr, /symlink/)
  assert.deepEqual(readdirSync(elsewhere), [])
  assert.equal(curlCalls(s), 0)
})

test("refuses a symlinked omarchy-gametime folder without downloading", () => {
  const s = sandbox()
  const elsewhere = join(s.root, "elsewhere")
  mkdirSync(join(elsewhere, "logos"), { recursive: true })
  symlinkSync(elsewhere, join(s.cache, "omarchy-gametime"))
  const r = run(s, [s.cache, "nba-sa.png", URL_OK])
  assert.notEqual(r.status, 0)
  assert.deepEqual(readdirSync(join(elsewhere, "logos")), [])
  assert.equal(curlCalls(s), 0)
})

test("refuses a cache folder that is a file", () => {
  const s = sandbox()
  writeFileSync(join(s.cache, "omarchy-gametime"), "not a folder")
  const r = run(s, [s.cache, "nba-sa.png", URL_OK])
  assert.notEqual(r.status, 0)
  assert.equal(curlCalls(s), 0)
})

test("keeps the old logo and no temporary file when the body is not a PNG", () => {
  const s = sandbox()
  assert.equal(run(s, [s.cache, "nba-sa.png", URL_OK]).status, 0)
  writeFileSync(s.body, "<html>not found</html>")
  const r = run(s, [s.cache, "nba-sa.png", URL_OK])
  assert.notEqual(r.status, 0)
  assert.match(r.stderr, /PNG/)
  assert.deepEqual(readFileSync(join(s.logos, "nba-sa.png")), PNG)
  assert.deepEqual(readdirSync(s.logos), ["nba-sa.png"])
})

test("rejects an empty or oversized download", () => {
  const s = sandbox()
  writeFileSync(s.body, "")
  assert.notEqual(run(s, [s.cache, "nba-sa.png", URL_OK]).status, 0)
  writeFileSync(s.body, Buffer.concat([PNG, Buffer.alloc(300001)]))
  assert.notEqual(run(s, [s.cache, "nba-sa.png", URL_OK]).status, 0)
  assert.deepEqual(readdirSync(s.logos), [])
})

test("leaves nothing behind when curl fails", () => {
  const s = sandbox()
  const r = run(s, [s.cache, "nba-sa.png", URL_OK], { FAKE_CURL_EXIT: "22" })
  assert.notEqual(r.status, 0)
  assert.deepEqual(readdirSync(s.logos), [])
})

test("rejects a bad name, a relative cache dir and a URL off ESPN's CDN", () => {
  const s = sandbox()
  assert.notEqual(run(s, [s.cache, "../nba-sa.png", URL_OK]).status, 0)
  assert.notEqual(run(s, [s.cache, "nba-sa", URL_OK]).status, 0)
  assert.notEqual(run(s, ["relative", "nba-sa.png", URL_OK]).status, 0)
  assert.notEqual(run(s, [s.cache, "nba-sa.png", "http://a.espncdn.com/x.png"]).status, 0)
  assert.notEqual(run(s, [s.cache, "nba-sa.png", "https://a.espncdn.com.evil.test/x.png"]).status, 0)
  assert.equal(curlCalls(s), 0)
})

console.log(`${passed} passed`)
