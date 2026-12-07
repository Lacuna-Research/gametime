# GameTime

An Omarchy bar plugin for following a team in the **NFL, NBA, MLB, NHL,
college football** (FBS and FCS) or **men's college basketball** (Division I).
The bar shows the next game, the live score while it's on, and the result once
it's over:

- **Before a game**: `@ MEM · Wed 3:30 AM`, or `Today` / `Tomorrow` and the
  time, in your timezone and language. Games more than a week away show the
  date.
- **During a game**: `SA 54–49 MEM · Q3 4:12`, highlighted.
- **After a game**: `W 112–104 @ MEM` (or `T 20–20` for a tie) for a few hours.

The icon follows the sport: basketball, football, baseball or hockey.

Click it for a card with two tabs:

- **Game Preview** (left-click): the team's record and standing, where to
  watch, the venue, the next few games and the last result.
- **Settings** (right-click): pick the league, then the team. College teams
  are picked by conference first. Also turn background checks on or off,
  choose how often it checks between games, and turn on notifications.

Middle-click refreshes.

## Install

```bash
omarchy plugin add https://github.com/Lacuna-Research/gametime --enable
```

## Settings

It follows the San Antonio Spurs until you pick another team in the Settings
tab. Settings are stored in the widget's entry in `~/.config/omarchy/shell.json`,
and can be set from a terminal too:

```bash
omarchy bar set lacuna.gametime league nfl
omarchy bar set lacuna.gametime team kc
omarchy bar set lacuna.gametime autoRefresh false --json
omarchy bar set lacuna.gametime refreshMinutes 60 --json
```

- **league**: `nfl`, `nba`, `mlb`, `nhl`, `ncaaf` (college football) or `cbb`
  (men's college basketball).
- **team**: for the NFL, NBA, MLB and NHL, the team's ESPN abbreviation in
  lowercase (`kc`, `sa`, `nyy`, `dal`). For college teams, the team's ESPN id:
  the number in its espn.com team page address (Texas A&M is `245`). Every
  team the Settings tab offers is in `Teams.js`.
- **autoRefresh**: check for updates in the background (default on). Off, it
  checks only when you open the card or middle-click.
- **refreshMinutes**: minutes between checks outside game time, 5–240
  (default 30).
- **notify**: notifications ten minutes before a game starts and with the
  final score (default off). Needs `autoRefresh`.

## More than one team

Put the widget on the bar more than once: each copy has its own settings, so
one can follow an NFL team and another a college basketball team. Right-click
a copy to change just that one. From a terminal, pick a copy by its place on
the bar (`--index` counts from 0 within the section):

```bash
omarchy bar set lacuna.gametime league nhl --section centerEnd --index 3
omarchy bar set lacuna.gametime team dal --section centerEnd --index 3
```

The Settings tab saves through the same `omarchy bar set` command, aimed at
its own entry in `shell.json`.

## Removing it

If you put more than one copy on the bar, drag the extra copies off first.
Then:

```bash
omarchy plugin remove lacuna.gametime
rm -r ~/.cache/omarchy-gametime
```

The first command takes the widget off the bar and deletes the plugin's
folder; the second deletes the cached team logos.

## Notifications

With **Notify me** on, GameTime sends a notification with the team's logo:

- ten minutes before a game starts, with the start time and where to watch;
- with the final score, when a game it saw in progress ends.

It finds out by checking in the background, so notifications need **Check in
the background** on. When two copies follow the same team, only one notifies.
Logos come from ESPN and are cached in `~/.cache/omarchy-gametime/logos/`.
`fetch-logo.sh` downloads them: it refuses a cache folder that is a symlink,
and saves only a PNG, renamed into place once it has fully arrived. When a
logo can't be saved, the notification goes out without it.

## Opening Settings from a key or the menu

`omarchy-shell shell summon lacuna.gametime` opens the card on Settings, for a
keybinding or an Omarchy menu entry:

```jsonc
"appearance.top-bar.indicators.gametime": {"icon":"󰠆","label":"GameTime","description":"Pick your team","action":"omarchy-shell shell summon lacuna.gametime"}
```

## How it works

GameTime reads ESPN's public endpoints with `curl`
(`site.api.espn.com/apis/site/v2/sports/<sport>/<league>/teams/<team>` and
`/schedule`). With auto refresh on, it checks every `refreshMinutes`, wakes up
ten minutes before the start, checks every minute during the game, and every
five minutes for a few hours after. Everything it downloads is size-limited,
and every string is checked and stripped of markup before it's shown.

The team lists in `Teams.js` come from ESPN too. College conferences change
most summers; regenerate the lists with:

```bash
tools/update-teams.sh
```

The parsing lives in `Model.js`, with tests:

```bash
node tests/model.test.mjs
node tests/fetch-logo.test.mjs
```

GameTime follows the language picked under Setup > Region > Language, in all
50 of Omarchy's languages. The strings are in `i18n/`, one file per language;
this checks every file against `en.json` and Omarchy's plural rules:

```bash
node tests/i18n.test.mjs
```

GameTime is not affiliated with the NFL, NBA, MLB, NHL, NCAA or ESPN.

## License

MIT. See `LICENSE`.
