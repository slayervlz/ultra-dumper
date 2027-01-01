# Ultra Dumper

Single-file Roblox executor tool inspired by Dex-style explorers. It combines a lazy game explorer, a script dumper, a remote inventory / spy, an auto-farm script maker, and a full dump writer.

Original implementation. No code copied from `DataExplorer.lua` or Dex.

## Load

Raw (main):

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kirty65/ultra-dumper/main/ultra_dumper.lua"))()
```

jsDelivr fallback:

```lua
loadstring(game:HttpGet("https://cdn.jsdelivr.net/gh/kirty65/ultra-dumper@main/ultra_dumper.lua"))()
```

The script is a single file: [`ultra_dumper.lua`](ultra_dumper.lua).

## Controls

| Input | Action |
|---|---|
| `RightShift` | Show / hide the window |
| Floating `UD` button | Drag to move, tap to reopen the window |
| Header drag | Move the window |
| `-` | Hide the window |
| `x` | Unload the script, restore the remote spy hook, destroy the GUI |

Re-running the script tears down the previous instance first through `getgenv().UltraDumper`.

## Tabs

### Explorer

- Lazy tree rooted at `game`, children sorted by name.
- Expand / collapse nodes, capped at 400 visible rows.
- Search by instance name or class name, capped at 300 results.
- Inspector shows common properties, class-specific properties, attributes, and tags.
- Copy path (`game.Workspace.Part`), copy Lua path (`game.Workspace:FindFirstChild("Part")`), and teleport to a selected `BasePart`.

### Scripts

- Scans every `LuaSourceContainer` (`Script`, `LocalScript`, `ModuleScript`).
- Source extraction chain: `.Source`, then `decompile(script)`, then `decompile(getscriptbytecode(script))`.
- Per-script preview, filter, copy source, save one script, or dump all scripts.
- Saves `scripts/<NNN>_<path>.lua`, `scripts/scripts_index.txt`, and `scripts/all_scripts.txt`.

### Remotes

- Lists `RemoteEvent`, `RemoteFunction`, `UnreliableRemoteEvent`, `BindableEvent`, and `BindableFunction`.
- Remote spy hooks `__namecall` through `hookmetamethod` and records `FireServer`, `InvokeServer`, `Fire`, and `Invoke` calls.
- Captured arguments are serialized as Lua literals; click a captured call to copy a runnable snippet.
- Manual fire / invoke panel accepts an argument list such as `"hello", 1, true`.
- Spy log can be copied or saved as `spy_log.txt`.

### Auto Maker

- Only server remotes are candidates: `RemoteEvent`, `RemoteFunction`, `UnreliableRemoteEvent`.
- Filtered out before scoring: `BindableEvent` / `BindableFunction`, and anything under `RobloxReplicatedStorage`, `CoreGui`, `PlayerGui`, `PlayerScripts`, `StarterGui`, `StarterPack`, or `StarterPlayer`.
- Scores discovered remotes using farm-related name tokens, class bonuses, negative keywords (internal services, chat, moderation, profiles, parties, integrity checks), and spy hits.
- A remote stays in the candidate list only when it has a positive keyword hit or a captured server call (spy hit) and its score is above zero.
- Auto-selects up to 12 remotes with score 3 or higher. Manual selection cap stays 25.
- The generated script is saved to `autofarm_generated.lua`, copied to the clipboard, and previewed.
- Generated script includes:
  - Draggable dark panel with `START` / `STOP`.
  - Per-remote `ON` / `OFF` and interval `-` / `+` buttons.
  - Replay of the last spied arguments for each remote; entries without captured args are labelled `no captured args` in the panel.
  - `hasArgs` and `argsSource` per entry, plus an `Args captured: X / N` header line.
  - Starts stopped by default (`StartEnabled = false` in `CONFIG`).
- Generating while some entries have no captured args raises a warning toast naming how many are empty.

Recommended flow:

1. Open **Remotes**, turn **Spy: ON**, then play the game and trigger each action (hit, collect, buy, etc.) once so real remote calls and arguments are captured.
2. Open **Auto Maker**, press **Scan & Score**.
3. Check the auto-selected picks; tick / untick remotes (max 25). Prefer entries tagged `args captured` or `spied`.
4. Press **Generate Auto Farm**.
5. Paste the copied script into your executor when you want to run it, or load `autofarm_generated.lua` from your executor workspace.

Without spy data, name heuristics still rank remotes, but most entries fire with empty arguments and gameplay remotes that validate arguments will reject or ignore them. Let spy capture the call first.

### Dump

- **Full Dump** writes scripts, game tree, remotes, spy log, capabilities, and a dump log in one run.
- **Dump Game Tree** writes `tree.txt` with attributes as JSON and tags.
- **Dump Remotes** writes `remotes.txt` with the last spied call per remote.
- **Dump Spy Log** writes `spy_log.txt`.
- **Copy Capabilities** copies the executor capability readout.

### Settings

- Executor capability list, output paths, controls reference, version info.
- Hide window and destroy / unload buttons.

## Output layout

When the executor exposes `writefile` (or `appendfile`):

```text
UltraDumper/<placeId>/
  autofarm_generated.lua
  capabilities.txt
  dump_log.txt
  remotes.txt
  spy_log.txt
  tree.txt
  scripts/
    001_Workspace_Model_Script.lua
    ...
    scripts_index.txt
    all_scripts.txt
```

If the executor has no `writefile`, the explorer, previews, clipboard copy, and capability readout still work. File dump buttons show a warning instead of writing.

## Executor capabilities

| Capability | Used for | Fallback |
|---|---|---|
| `writefile` / `appendfile` | Dumping scripts, tree, remotes, logs | Clipboard + in-UI preview |
| `makefolder` / `isfolder` | Creating the output tree | Writes into the folder path as-is |
| `decompile` | Extracting protected script source | `.Source` only |
| `getscriptbytecode` | Second decompile path | Skipped |
| `setclipboard` | Copy buttons, source fallback | Copy buttons report unavailable |
| `hookmetamethod` + `getnamecallmethod` | Remote spy | Spy reports unavailable |
| `getrawmetatable` + `setreadonly` | Raw `__namecall` fallback lookup | Hook relies on `hookmetamethod` return |
| `checkcaller` | Ignoring our own remote calls | Records all calls |
| `newcclosure` | Protecting the hook function | Raw closure |
| `gethui` | Mounting the GUI | `CoreGui`, then `PlayerGui` |
| `loadstring` | Parsing manual fire arguments and generated `argsSource` | Manual args disabled |
| `protectgui` | Optional GUI protection | Skipped |

## Limits

- Tree rows: 400 visible; search: 300 results; tree dump: 50,000 nodes / 8 MiB.
- Script scan: 250,000 visited instances; per-script cache: 1 MiB; total cache: 16 MiB; `all_scripts.txt`: 16 MiB.
- Spy: 400 calls kept in memory; argument strings capped at 2,000 chars; nesting depth 6; 24 table items.
- Auto Maker: 80 scored candidates; auto-select up to 12 with score 3+; manual selection cap 25 remotes.
- Output previews: 60,000 chars in the GUI. Files keep their full content up to the caps above.

## Notes

- Protected scripts may not decompile depending on the executor; failed entries are listed with the reason in `scripts_index.txt`.
- Remotes fired before the spy hook is installed are not captured.
- The auto-farm generator produces a starter wired to discovered remotes. Arguments come from the last spied call per remote; if you never triggered the action while Spy was ON, the entry has no args and likely no-ops on the server. Game-specific cooldowns and quest progression still apply.
- Syntax checks: `ultra_dumper.lua` and the generated auto-farm template both parse with Lua 5.3 / Luau-compatible syntax. Runtime behavior depends on the executor and game; no Roblox client was available in the build environment.

## Extras

### Water Mini-Game Auto Farm (`extras/water_mini_autofarm.lua`)

Standalone state-driven auto player for place `139630962641651` (PourDuel water mini-games). It does not use Auto Maker or the remote spy — it reads the live `PourDuel` model attributes and fires the real `ReplicatedStorage.PourShared.Remotes.Action` protocol per round.

Load:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kirty65/ultra-dumper/main/extras/water_mini_autofarm.lua"))()
```

Usage:

1. Sit at a PourDuel table seat (the seat part's `Owner` attribute equals your `UserId`).
2. Be in a round. The GUI uses [kirty65/gui-library](https://github.com/kirty65/gui-library) (raw + jsDelivr fallback), theme `Sky`, opened with **RightShift**.
3. Tabs: **Farm** (Auto Farm master toggle + Auto Slap toggle and target slider), **Status** (live state, sends, last slap), **Info**, and the library's built-in **Settings** (theme, keybind, center/hide/destroy GUI).
4. Auto Slap is its own toggle and keeps working while Auto Farm is off. Re-running the loadstring destroys the previous instance via `getgenv().WaterMiniAutoFarm`.

What it drives:

- `vote` — uniform random pick among the usable non-`flood` modes in `VoteModes`; honours `VoteLock` (if usable and non-`flood`) and `VoteEnds`, one vote per round/VoteEnds, retries if the send fails.
- `start` / `stop` — simulates the client pour model (`Model.step`, glass flow, `Mod` turbo 1.8, `Ice` schedule, sink `dip`) and picks the longest hold that lands inside `Config.Target` (aim ~0.68, or sink total ~0.60 capped at load 0.640) without crossing the `PourLimit` written on PlayerGui. `stop` uses the planned `heldSteps * Pour.step`.
- `mini` — pump (sends each beat's exact millisecond from `PumpMath.beats`/`judge`, not the tick arrival time), line (solves press + release against the moving `MiniMath.lineAt` target through glass `hAt` and sends the solved `a`/`b` exactly), color (cumulative base-5 prefix sent every 40 ms from `pickAt`), splash (first `go` observation, clamped to `Config.Minis.splash.minRt`), balloon (tracks `air`/`rate` against `limitMax = 11`: holds to ~1.9 s when there is room, otherwise passes after the 0.25 s minHold with a 0.35 s safety margin before burst), plug (open holes from the local seat part's `PlugOpen` bitmask, retried every 60 ms over the game's 50 ms `minGap`), penguin (first tile whose `IceMath.melt` keeps the center), cups (slot from `finalSlots` inverse permutation for `rows[mySeat][dry]`), roulette (`hide`/`pull` random bucket/handle pick 1..3).
- `slap` — reads the `Slap` attribute, waits for `Phase == "Slap"` with `info.by == my seat`, and sends `Action:FireServer("slap", round, pressAt)` where `pressAt = info.aim + target / 0.92` (`PourShared.Config.Slap.speed0`). Because the client/server compute `cursor(t) = t * speed0` on the first forward segment, the sent timestamp makes the cursor equal the slider target exactly instead of depending on when the frame leaves. Default target `0.990` (ULTRA zone is `0.975..1.000`, 37 dmg); slider range `0.976..1.000`, rounding 3. Deduped per `info.at`/round; fires `fireLead = 15 ms` ahead of `pressAt` so a 12 ms loop tick or frame hitch cannot land past the window, while the argument stays `pressAt`. A failed fire leaves the key unmarked and retries inside the window.

Verified with Lua 5.3 syntax parse and a fengari mock harness (26 tests: random vote bounds/dedupe/retry, pour/stop/sink/turbo/ice/limits, all 9 minis including fast-rate and near-full balloon passes, and Auto Slap tests covering exact pressAt/cursor/ULTRA, seat/phase/window guards, independent toggle, slider range, and failed-fire retry). No live Roblox client was available in the build environment.

## Repository layout

```text
ultra_dumper.lua        assembled single-file release
parts/                  source parts used to build the release
extras/                 standalone companion scripts (water_mini_autofarm.lua)
README.md
```

To rebuild after editing `parts/`:

```powershell
$parts = Get-ChildItem .\parts -Filter *.lua | Sort-Object Name
$sb = New-Object System.Text.StringBuilder
foreach ($f in $parts) { [void]$sb.Append([IO.File]::ReadAllText($f.FullName)); [void]$sb.Append("`n") }
[IO.File]::WriteAllText("$PWD\ultra_dumper.lua", $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
```
