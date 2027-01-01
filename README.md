# Ultra Dumper v2.0.0

Single-file Roblox executor tool inspired by Dex-style explorers. It combines a lazy game explorer, a deep script dumper, a remote inventory / spy, a configurable scan engine, an auto-farm script maker, and a multi-file dump writer.

Original implementation. No code copied from `DataExplorer.lua` or Dex.

## What's new in 2.0.0

- **Scanner tab** with live snapshot stats, editable limits, `Run Full Scan`, `Stop`, script delta **Watch**, `Save Config` / `Reload` / `Defaults` / `Copy Config`.
- **Shared scan engine** (`Scan`): fast `game:GetDescendants()` path with TTL snapshot cache, yielded DFS fallback with depth + visited caps, cancel support, and detached (unparented) instance collection via `getinstances` / `getnilinstances`.
- **Persistent runtime config** at `UltraDumper/config.json`; every scan/dump/spy cap is clamped and adjustable from the Scanner tab or `getgenv().UltraDumper.Config.set(key, value)`.
- **Deeper script pass**: `.Source` -> `getscriptbytecode` -> `decompile(script)` -> `decompile(bytecode)`, bytecode files, duplicate detection via sampled hash, `require()` dependency hints, RunContext / Enabled metadata, per-method counts, partial results on cancel.
- **Richer dumps**: detailed `tree.txt` (attrs, tags, value/asset/text fields, detached section), `properties.txt` (TSV), `assets.txt` + `asset_ids.txt`, `remotes.txt` + `remotes.json`, `report.txt`, `bytecode/`.
- **Spy upgrades**: captures `InvokeServer` / `Invoke` return values, per-remote call counts, total captured counter, inbound connection inventory via `getconnections`.
- **Explorer**: prefix search (`name:`, `class:`, `path:`, `tag:`, `attr:key=value`, `det:`), searches detached instances, higher caps.
- ~40 executor capabilities probed instead of 15.

## Load

Raw (main):

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kirty65/ultra-dumper/main/ultra_dumper.lua"))()
```

jsDelivr fallback:

```lua
loadstring(game:HttpGet("https://cdn.jsdelivr.net/gh/kirty65/ultra-dumper@main/ultra_dumper.lua"))()
```

Diagnostic loader (tries raw, jsDelivr, catbox; prints the real error instead of failing silent):

```lua
local urls = {
    "https://raw.githubusercontent.com/kirty65/ultra-dumper/main/ultra_dumper.lua?t=" .. os.time(),
    "https://cdn.jsdelivr.net/gh/kirty65/ultra-dumper@main/ultra_dumper.lua?t=" .. os.time(),
    "https://files.catbox.moe/bmtjwy.lua?t=" .. os.time(),
}
local src, lastErr
for _, u in ipairs(urls) do
    local ok, res = pcall(function() return game:HttpGet(u) end)
    if ok and type(res) == "string" and #res > 100000 then src = res break end
    lastErr = tostring(res)
    warn("[UltraDumper] fetch failed: " .. u .. " -> " .. tostring(res))
end
if not src then error("UltraDumper: all mirrors failed: " .. tostring(lastErr), 0) end
local fn, compErr = loadstring(src, "UltraDumper")
if not fn then error("UltraDumper: compile failed: " .. tostring(compErr), 0) end
local ok, runErr = pcall(fn)
if not ok then error("UltraDumper: runtime failed: " .. tostring(runErr), 0) end
print("[UltraDumper] loaded " .. #src .. " bytes")
```

The script is a single file: [`ultra_dumper.lua`](ultra_dumper.lua). Every load writes `UltraDumper/last_load.txt` in the executor workspace (version, place, executor, time, `ui=true/false`, or the UI build error) so a silent failure leaves evidence on disk.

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
- Expand / collapse nodes, capped at `Config.maxTreeRows` (default 1200 visible rows).
- Search covers the whole game **plus detached instances**, capped at `Config.maxSearchRows` (default 1500 results).
- Search prefixes: `name:<text>`, `class:<text>`, `path:<text>`, `tag:<text>`, `attr:<key>`, `attr:<key>=<value>`, `det:`. Plain text matches name, class, full path, and tags.
- Clicking a detached result selects and inspects it directly (`Detached instance: ...` status).
- Inspector shows common properties, class-specific properties, attributes, and tags.
- Copy path (`game.Workspace.Part`), copy Lua path (`game.Workspace:FindFirstChild("Part")`), and teleport to a selected `BasePart`.

### Scripts

- Scans every `LuaSourceContainer` (`Script`, `LocalScript`, `ModuleScript`), including detached ones from `getinstances` / `getnilinstances`.
- Source extraction chain: `.Source`, `getscriptbytecode(script)`, `decompile(script)`, `decompile(bytecode)`. Preview header lists every method attempted, hash, bytecode size, context, enabled state, and `require()` hints.
- Duplicate content is hashed (sampled djb2) and marked `duplicate of #N` in the index.
- Scripts over the `maxScriptCache` memory budget are marked **on-demand** (`not cached`), not failed: their metadata, hash, and bytecode are kept, and the source is re-extracted from the live instance when previewed, saved, or dumped. `Dump All` rescans game scripts first, then writes cache + on-demand sources.
- Per-script preview, filter, copy source, save one script, or dump all scripts. `Stop` cancels the running scan and keeps partial results.
- Saves `scripts/<NNN>_<path>.lua`, `scripts/scripts_index.txt`, `scripts/all_scripts.txt`, and `bytecode/<NNN>_<path>.luac` when bytecode is available and `storeBytecode` is on.
- The Scripts scan uses the shared snapshot; `Scan.cancel()` / the Stop buttons stop it cleanly.

### Remotes

- Lists `RemoteEvent`, `RemoteFunction`, `UnreliableRemoteEvent`, `BindableEvent`, and `BindableFunction` with class, detached flag, attrs, tags, inbound handler counts (`getconnections`), and last spied call.
- Remote spy hooks `__namecall` through `hookmetamethod` and records `FireServer`, `InvokeServer`, `Fire`, and `Invoke` calls. `InvokeServer` / `Invoke` return values are captured alongside the call.
- Captured arguments are serialized as Lua literals; click a captured call to copy a runnable snippet. Per-remote call counts and a total captured counter are tracked.
- Manual fire / invoke panel accepts an argument list such as `"hello", 1, true`.
- Spy log can be copied or saved as `spy_log.txt`.

### Scanner

- Live stats: snapshot summary (node count, traversal mode, detached count, caps/cancel flags), script scan counts, remote count, spy captured, watch state.
- Limits are editable inline: `maxVisited`, `maxDepth`, `detachedLimit`, `snapshotTtl`, `maxScriptBytes`, `maxScriptCache`, `maxAllScriptsBytes`, `maxBytecodeBytes`, `maxTreeNodes`, `maxTreeText`, `maxPropertyRows`, `maxPropertyText`, `maxAssetRefs`, `maxSpyCalls`, `maxArgsString`, `maxTableItems`, `maxArgsDepth`, `maxPreview`, `maxTreeRows`, `maxSearchRows`, `watchInterval`.
- Toggles: `fastScan` (GetDescendants fast path), `includeDetached`, `storeBytecode`.
- Buttons: **Run Full Scan** (snapshot + scripts + remotes), **Stop** (`Scan.cancel`), **Watch** (periodic delta watcher for new/removed scripts, interval from `watchInterval`), **Save Config** (`UltraDumper/config.json`), **Reload**, **Defaults**, **Copy Config**.
- Values clamp to safe bounds on submit; saved config auto-loads on next launch.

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

- **Full Dump** runs the full pipeline in one exclusive run: scripts (+ bytecode), detailed tree, properties, assets, remotes (txt + json), spy log, capabilities, report, and `dump_log.txt`.
- **Dump Game Tree** writes `tree.txt` via the sorted yielded walker: structure, attributes as JSON, tags, value/asset/text fields, and a detached-instances section.
- **Dump Properties** writes `properties.txt`: TSV `path<TAB>class<TAB>property<TAB>value` rows for schema properties plus `@attr:<key>` and `@tags` rows.
- **Dump Assets** writes `assets.txt` (unique `rbxassetid://` ids, ref counts, up to 6 owners) and `asset_ids.txt` (sorted ids), scanning instance properties, attributes, and dumped script sources.
- **Dump Remotes** writes `remotes.txt` and `remotes.json` with attrs, tags, inbound connection counts, detached flags, and last spied call/return.
- **Dump Spy Log** writes `spy_log.txt`; **Report** writes `report.txt` (snapshot, top classes, script/remote/spy summaries, output checklist).
- **Stop Dump** cancels the running dump at the next yield; **Copy Log** copies the full log; **Copy Capabilities** copies the executor capability readout.

### Settings

- Executor capability list, output paths, controls reference, version info.
- Hide window and destroy / unload buttons.

## Output layout

When the executor exposes `writefile` (or `appendfile`):

```text
UltraDumper/
  config.json                 (saved Scanner config)
  <placeId>/
    autofarm_generated.lua
    capabilities.txt
    dump_log.txt
    report.txt
    tree.txt
    properties.txt
    assets.txt
    asset_ids.txt
    remotes.txt
    remotes.json
    spy_log.txt
    bytecode/
      001_Workspace_Model_Script.luac
      ...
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
| `getscriptbytecode` | Bytecode capture + second decompile path | Skipped (index notes `no getscriptbytecode`) |
| `getinstances` / `getnilinstances` | Detached (unparented) instance scan | In-game nodes only |
| `getconnections` | Inbound remote handler counts in Remotes inventory | `inbound` omitted |
| `getscripthash` / `getloadedmodules` / `getrunningscripts` | Probed in capability readout | Listed as NO |
| `hookfunction` / `getupvalues` / `getconstants` / `getprotos` / `getgc` | Probed in capability readout | Listed as NO |
| `isfile` / `listfiles` | Output/report existence checks | `readfile` probe fallback |
| `setclipboard` | Copy buttons, source fallback | Copy buttons report unavailable |
| `hookmetamethod` + `getnamecallmethod` | Remote spy | Spy reports unavailable |
| `getrawmetatable` + `setreadonly` | Raw `__namecall` fallback lookup | Hook relies on `hookmetamethod` return |
| `checkcaller` | Ignoring our own remote calls | Records all calls |
| `newcclosure` | Protecting the hook function | Raw closure |
| `gethui` | Mounting the GUI | `CoreGui`, then `PlayerGui` |
| `loadstring` | Parsing manual fire arguments and generated `argsSource` | Manual args disabled |
| `protectgui` | Optional GUI protection | Skipped |

## Limits (all live in `Config`, editable in Scanner, clamped by `Config.BOUNDS`)

| Key | Default | Range |
|---|---|---|
| `maxVisited` | 800,000 | 1,000 – 5,000,000 |
| `maxDepth` | 128 | 4 – 1,024 |
| `detachedLimit` | 5,000 | 0 – 100,000 |
| `snapshotTtl` | 4 s | 0 – 120 |
| `maxScriptBytes` | 4 MiB | 4 KiB – 32 MiB |
| `maxScriptCache` | 64 MiB | 1 MiB – 512 MiB |
| `maxAllScriptsBytes` | 64 MiB | 1 MiB – 512 MiB |
| `maxBytecodeBytes` | 2 MiB | 4 KiB – 32 MiB |
| `maxTreeNodes` | 500,000 | 1,000 – 5,000,000 |
| `maxTreeText` | 64 MiB | 1 MiB – 512 MiB |
| `maxPropertyRows` | 250,000 | 1,000 – 5,000,000 |
| `maxPropertyText` | 64 MiB | 1 MiB – 512 MiB |
| `maxAssetRefs` | 250,000 | 1,000 – 5,000,000 |
| `maxSpyCalls` | 2,000 | 100 – 20,000 |
| `maxArgsString` | 8,000 | 200 – 100,000 |
| `maxTableItems` | 64 | 4 – 512 |
| `maxArgsDepth` | 10 | 1 – 24 |
| `maxPreview` | 250,000 | 5,000 – 2,000,000 |
| `maxTreeRows` | 1,200 | 100 – 5,000 |
| `maxSearchRows` | 1,500 | 50 – 10,000 |
| `watchInterval` | 8 s | 1 – 300 |

Booleans: `fastScan` (default on), `includeDetached` (on), `storeBytecode` (on).
Auto Maker limits stay fixed: 80 scored candidates; auto-select up to 12 with score 3+; manual selection cap 25 remotes.
Output previews truncate at `maxPreview`; files keep content up to the caps above.

## Notes

- Protected scripts may not decompile depending on the executor; failed entries are listed with the reason in `scripts_index.txt`.
- Remotes fired before the spy hook is installed are not captured.
- The auto-farm generator produces a starter wired to discovered remotes. Arguments come from the last spied call per remote; if you never triggered the action while Spy was ON, the entry has no args and likely no-ops on the server. Game-specific cooldowns and quest progression still apply.
- Detached instances come from executor functions (`getinstances` / `getnilinstances`); without them the detached section is simply empty.
- `getscriptbytecode` output is written raw as `.luac`; it is executor-defined bytecode, not Garry's Mod Lua bytecode.
- Syntax checks: `ultra_dumper.lua` and the generated auto-farm template both parse with Lua 5.3 / Luau-compatible syntax. Core scan/extract/dump paths are exercised with a fengari mock harness (stubbed Roblox globals + in-memory FS); runtime behavior depends on the executor and game, no Roblox client was available in the build environment.
- Programmatic API: `getgenv().UltraDumper` exposes `Version`, `Config`, `Scan`, `Scripts`, `Remotes`, `Spy`, `Dump`, `Maker`, `Cap`, `Destroy`, and `Open(tab)`.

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
- `mini` — pump (sends each beat's exact millisecond from `PumpMath.beats`/`judge`, not the tick arrival time), line (solves press + release against the moving `MiniMath.lineAt` target through glass `hAt` and sends the solved `a`/`b` exactly), color (cumulative base-5 prefix sent every 40 ms from `pickAt`), splash (first `go` observation, clamped to `Config.Minis.splash.minRt`), balloon (passes at the first tick after the 0.25 s server minHold, ~0.265 s with a 15 ms lead, regardless of `air`/`rate` so a hot or fast balloon never pops on you), plug (open holes from the local seat part's `PlugOpen` bitmask, retried every 60 ms over the game's 50 ms `minGap`), penguin (first tile whose `IceMath.melt` keeps the center), cups (slot from `finalSlots` inverse permutation for `rows[mySeat][dry]`), roulette (`hide`/`pull` random bucket/handle pick 1..3).
- `slap` — reads the `Slap` attribute, waits for `Phase == "Slap"` with `info.by == my seat`, and sends `Action:FireServer("slap", round, pressAt)` where `pressAt = info.aim + target / 0.92` (`PourShared.Config.Slap.speed0`). Because the client/server compute `cursor(t) = t * speed0` on the first forward segment, the sent timestamp makes the cursor equal the slider target exactly instead of depending on when the frame leaves. Default target `0.990` (ULTRA zone is `0.975..1.000`, 37 dmg); slider range `0.976..1.000`, rounding 3. Deduped per `info.at`/round; fires `fireLead = 15 ms` ahead of `pressAt` so a 12 ms loop tick or frame hitch cannot land past the window, while the argument stays `pressAt`. A failed fire leaves the key unmarked and retries inside the window.

Verified with Lua 5.3 syntax parse and a fengari mock harness (26 tests: random vote bounds/dedupe/retry, pour/stop/sink/turbo/ice/limits, all 9 minis including fast-rate and near-full balloon passes, and Auto Slap tests covering exact pressAt/cursor/ULTRA, seat/phase/window guards, independent toggle, slider range, and failed-fire retry). No live Roblox client was available in the build environment.

## Repository layout

```text
ultra_dumper.lua        assembled single-file release
parts/                  source parts used to build the release
  01_core.lua           version, constants, Config, helpers, Lua serializer
  02_fs_caps.lua        capability probes, filesystem helpers, config load/save, dump log
  03_scan_core.lua      Scan engine: snapshot, cache, DFS fallback, detached, walk
  03_scripts.lua        script scan/extract/watch, index + bytecode dump
  04_spy_dump.lua       remote spy, remotes inventory, tree/properties/assets/report/full dump
  05_maker.lua          auto-farm maker
  06_ui_core.lua        UI toolkit, sidebar, pages, toasts, drag
  07_explorer.lua       Explorer tab + search
  08_scripts_remotes_ui.lua  Scripts + Remotes tabs
  09_maker_dump_settings_ui.lua  Auto Maker + Scanner + Dump + Settings tabs
  10_init.lua           init, API exposure, destroy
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
