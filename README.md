# GameTime

An Omarchy bar plugin for following an NBA team. The bar shows the next game,
the live score while it's on, and the result once it's over:

- **Before a game**: `@ MEM · Wed 3:30 AM`, or `Today` / `Tomorrow` and the
  time, in your timezone and language.
- **During a game**: `SA 54–49 MEM · Q3 4:12`, highlighted.
- **After a game**: `W 112–104 @ MEM` for a few hours.

Left-click it for a card with the team's record and standing, where to watch,
the arena, the next few games and the last result. Middle-click refreshes.

## Install

```bash
omarchy plugin add https://github.com/Lacuna-Research/gametime --enable
```

## Settings

It follows the San Antonio Spurs until you pick another team. Settings are
stored in the widget's entry in `~/.config/omarchy/shell.json`, and can be set
from a terminal:

```bash
omarchy bar set lacuna.gametime team lal
omarchy bar set lacuna.gametime autoRefresh false --json
omarchy bar set lacuna.gametime refreshMinutes 60 --json
```

- **team**: the team's ESPN abbreviation: `atl`, `bos`, `bkn`, `cha`, `chi`,
  `cle`, `dal`, `den`, `det`, `gs`, `hou`, `ind`, `lac`, `lal`, `mem`, `mia`,
  `mil`, `min`, `no`, `ny`, `okc`, `orl`, `phi`, `phx`, `por`, `sac`, `sa`,
  `tor`, `utah`, `wsh`.
- **autoRefresh**: check for updates in the background (default on). Off, it
  checks only when you open the card or middle-click.
- **refreshMinutes**: minutes between checks outside game time, 5–240
  (default 30).

More than one team? Put the widget on the bar again; each copy has its own
settings.

## How it works

GameTime reads ESPN's public NBA endpoints with `curl`
(`site.api.espn.com/.../nba/teams/<team>` and `/schedule`). With auto refresh
on, it checks every `refreshMinutes`, wakes up ten minutes before tip-off,
checks every minute during the game, and every five minutes for a few hours
after. Everything it downloads is size-limited, and every string is checked
and stripped of markup before it's shown.

The parsing lives in `Model.js`, with tests:

```bash
node tests/model.test.mjs
```

GameTime is not affiliated with the NBA or ESPN.

## License

MIT. See `LICENSE`.
