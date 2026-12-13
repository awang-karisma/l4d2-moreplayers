# L4D2 More Players

> **Status: pre-release (0.x).** Every module planned for 1.0 is implemented, but the plugin hasn't been play-tested on a live server yet. Don't run it on a public server before 1.0.0. Remove this note when 1.0 ships.

One SourceMod plugin that lets a Left 4 Dead 2 dedicated server run **more than four survivors** (8, 12, up to the engine's client limit) in co-op, realism and survival. It also includes the fixes that 5+ survivor games need.

The usual setup means collecting about 25 plugins, 5 extensions and a dozen cvars from different forum threads. This plugin replaces all of that with:

- **one** `.smx`, **one** gamedata file and **one** translation file;
- **two** standard dependencies: [L4DToolZ](https://github.com/lakwsh/l4dtoolz), which raises the engine's client limit, and [Left4DHooks](https://forums.alliedmods.net/showthread.php?t=321696), the common L4D2 plugin library that most modded servers already run;
- a config file where the only setting most servers change is how many players to allow.

Every fix is a separate module. If a game update breaks a module's signature, only that module turns off, with a clear message in the log and in `sm_l4d2mp_status`. The rest of the plugin keeps working.

## Requirements

| Requirement | Version | Notes |
|---|---|---|
| Left 4 Dead 2 dedicated server | current Steam build | **Linux only** in 1.x. Listen servers are not supported. |
| [Metamod:Source](https://www.sourcemm.net/) | 1.12 or newer | |
| [SourceMod](https://www.sourcemod.net/) | 1.12 or newer | Uses the DHooks, SDKTools and SDKHooks extensions that ship with SourceMod. |
| [L4DToolZ](https://github.com/lakwsh/l4dtoolz) | 2.5.1 or newer (`-main` build) | Native Valve server plugin. Raises the 18-client engine limit and controls lobby reservation. **Required.** |
| [Left 4 DHooks Direct](https://forums.alliedmods.net/showthread.php?t=321696) (Left4DHooks) | 1.175 or newer | SourceMod plugin + gamedata. **Required.** The plugin checks the version at startup. |
| [Actions](https://forums.alliedmods.net/showthread.php?t=336374) extension | any current | **Optional.** Only the `target_replace` module (infected keep the correct target when a survivor is replaced) uses it; without it, that one module is turned off. |

**Not required:** Source Scramble, Stripper:Source, MultiColors, or any of the individual fix plugins listed under [Credits](#credits). The individual fix plugins must be **removed**: the plugin refuses to start while any of them is loaded (see [Incompatible plugins](#incompatible-plugins)).

## Installation

1. **Install L4DToolZ.** Download `l4dtoolz-<version>-main.zip` from the [L4DToolZ releases](https://github.com/lakwsh/l4dtoolz/releases) and extract `l4dtoolz.so` and `l4dtoolz.vdf` into `left4dead2/addons/`. The `2155` archive is for special servers; don't use it.
2. **Install Left4DHooks** if it isn't already installed. Download the current release from the [Left4DHooks thread](https://forums.alliedmods.net/showthread.php?t=321696) and extract its `addons/sourcemod/` folders (`plugins`, `gamedata`, `data`) into `left4dead2/addons/sourcemod/`.
3. **Install this plugin.** Download `l4d2-moreplayers-<version>.zip` from this repo's releases and extract it into `left4dead2/`. It contains:
   ```
   addons/sourcemod/plugins/l4d2_moreplayers.smx
   addons/sourcemod/gamedata/l4d2_moreplayers.txt
   addons/sourcemod/translations/l4d2_moreplayers.phrases.txt
   addons/sourcemod/scripting/…            (source, GPL)
   ```
4. **Raise the client limit at launch.** Add this to the server's command line:
   ```
   +sv_setmax 31
   ```
   L4DToolZ recommends 31 as the maximum because 32 has crashed servers since The Last Stand update. Survivor bots, special-infected bots and spectators each use a slot, so leave headroom. [Configuration](#configuration) explains how slots are counted.
5. **Start the server once.** It generates `cfg/sourcemod/l4d2_moreplayers.cfg`. Set `l4d2mp_max_players`, then restart the server (settings are read only at server start).
6. **Check:** run `sm_l4d2mp_status` in the server console. Every module should show `active`; if one shows `unavailable`, the line explains why. If the plugin refused to start, `sm plugins list` and the SourceMod error log say why (usually a conflicting plugin, or L4DToolZ or Left4DHooks missing or out of date).

### Building from source

```bash
make            # downloads the pinned SourceMod compiler, builds build/package/
make package    # build/l4d2-moreplayers-<version>.zip
make check      # gamedata key check + compile with warnings as errors
```

You can also compile `scripting/l4d2_moreplayers.sp` directly with `spcomp`. Put `scripting/include` (which contains the pinned Left4DHooks and Actions includes) on the include path, then install the `.smx` with the gamedata and translation files from this repository.

### Releases and versioning

Releases are built and published by GitHub Actions with [semantic-release](https://semantic-release.gitbook.io/). The version comes from the [Conventional Commits](https://www.conventionalcommits.org/) messages since the last release, and `CHANGELOG.md` is generated from them.

| Branch | Publishes | Example |
|---|---|---|
| `dev` | a **prerelease** on every push with a releasable commit | `0.2.0-dev.3` |
| `main` | a **stable release** when the `dev` → `main` pull request is merged | `0.2.0` |

| Commit | Version bump |
|---|---|
| `fix(…)`, `perf(…)`, `revert`, `chore(gamedata): …` | patch |
| `feat(…)` | minor |
| `feat!:` / `BREAKING CHANGE:` footer | major (moves 0.x to 1.0.0) |
| `docs`, `ci`, `build`, `refactor`, `test`, other `chore` | none |

Work flows `feature branch → dev → main`. Each push to `dev` opens or updates one `dev` → `main` pull request. Merge it with **Create a merge commit** (not squash or rebase), so the original commit messages reach `main`. After a stable release, `main` is merged back into `dev` automatically.

Every release attaches `l4d2-moreplayers-<version>.zip`, and the plugin reports the same version in `l4d2mp_version`. Prereleases are marked as such on the releases page; servers should run stable releases.

Repository setup for maintainers:

- **`REPOSITORY_PUSH_ACCESS` secret** (optional, recommended): a fine-grained token with *Contents* and *Pull requests* write access. Without it the workflows use `GITHUB_TOKEN`, which can't push the release commit to a protected `main`, and its pull requests don't trigger the build workflow. With `GITHUB_TOKEN`, enable *Settings → Actions → General → Allow GitHub Actions to create and approve pull requests*.
- **`SM_URL` variable** (optional): an exact SourceMod tarball URL for release builds. Without it, releases use the compiler pinned in `release.yml`.
- The root commit is tagged `v0.0.0` as the version baseline, so the first release is `0.1.0` rather than `1.0.0`. Push it once with `git push origin v0.0.0`; the release workflow stops with an error while no `v*` tag exists. Every later tag is created by the workflow.
- Release tooling runs on Node 26 with pnpm (`pnpm install`, then `pnpm exec semantic-release --dry-run` to preview the next version locally).

## Configuration

Everything is in `cfg/sourcemod/l4d2_moreplayers.cfg`. Most servers only change the first setting.

**Settings are read once, when the server starts.** Changing a cvar later only logs a reminder; restart the server to apply it. The plugin changes how many players the server holds, which can't safely change mid-game. For the same reason the plugin must be loaded at server start: `sm plugins load` on a running server is refused.

| Cvar | Default | Meaning |
|---|---|---|
| `l4d2mp_max_players` | `8` | Maximum human players. Applied to L4DToolZ's `sv_maxplayers` and to `sv_visiblemaxplayers`. |
| `l4d2mp_survivor_limit` | `8` | Maximum survivors. A joining player gets a new survivor bot to take over until this limit; after that they spectate. |
| `l4d2mp_min_survivors` | `4` | Survivors present at round start; bots fill the gap. Also sets the game's `survivor_limit`; don't set that cvar yourself. |
| `l4d2mp_lobby` | `1` | `0` leave lobby reservation alone; `1` remove the reservation once the lobby is full, so players 5+ can join; `2` never reserve (direct connect / server browser only). |
| `l4d2mp_extra_kits` | `1` | Add first-aid kits in the starting saferoom and at the finale for each survivor beyond four. |
| `l4d2mp_spawn_loadout` | `weapon_smg,weapon_pistol` | What a survivor spawned mid-round receives: comma-separated `give` names (`weapon_rifle`, `weapon_first_aid_kit`, ...). A pistol is added if the list has no secondary weapon. Empty keeps the bot's default items. |
| `l4d2mp_spawn_health` | `80` | Permanent health of a survivor spawned mid-round. |
| `l4d2mp_spawn_temp_health` | `20` | Temporary health of a survivor spawned mid-round. |
| `l4d2mp_spawn_invincible` | `3.0` | Seconds of protection after a mid-round spawn. |
| `l4d2mp_join_command` | `1` | Allow spectators to use `!join`. |
| `l4d2mp_bot_items_drop` | `1` | When a surplus bot is removed, leave its items on the floor (`1`) or delete them (`0`). |
| `l4d2mp_enable` | `1` | Master switch. |
| `l4d2mp_fix_<module>` | `1` | Advanced: turn off one fix module (for example to narrow down a bug). `sm_l4d2mp_status` lists the module names. |

The plugin also sets `precache_all_survivors 1`, which mixed survivor sets need. It never changes `sv_consistency` or `sv_steam_bypass`.

**Slot budget.** `sv_setmax` must cover humans + extra survivor bots + special-infected bots + spare. With `l4d2mp_max_players 8` the default `+sv_setmax 31` leaves plenty. If the budget is too small, `sm_l4d2mp_status` warns about it.

### Commands

| Command | Who | Purpose |
|---|---|---|
| `!join`, `!js` | players | Join the survivor team from spectator, spawning a bot to take over if needed. |
| `sm_l4d2mp_status` | admin / console | Version, Left4DHooks version, `sv_maxplayers`, slot budget, number of memory patches applied, lobby state, the state of every module, and settings changed since start (`pending`). |
| `sm_l4d2mp_addbot [count]` | admin (`ADMFLAG_CHEATS`), console | Spawn extra survivor bots (testing). They stay until someone takes them over. |

## Incompatible plugins

This plugin replaces the plugins listed under [Credits](#credits) and won't run alongside them, or alongside other survivor or lobby managers. At startup it checks the loaded plugins. If it finds a conflict, it refuses to start and lists **every** plugin to remove in `sm plugins list` and the SourceMod error log. A conflicting plugin loaded later makes it unload itself at the next map.

Remove before installing:
- every original plugin it replaces (`l4dmultislots`, `l4d_CreateSurvivorBot`, `l4d_unreservelobby`, `Defib_Fix`, `l4d_survivor_identity_fix` and the rest in [CREDITS.md](CREDITS.md));
- other survivor or slot managers: Bebop, SuperVersus, ABM, Bots Control in Coop;
- lobby managers such as `l4d2_rmc`, and character managers that change survivor identities;
- other upgrade pack fixes (`l4d2_upgradepackfix`, `l4d2_upgrade_block`);
- `spawn_infected_nolimit`: the `map_tank` module includes its tank-spawn code, so its admin spawn commands (`sm_dzspawn`, `sm_mdzs`) go away with it.

Left4DHooks is required and stays. Source Scramble and Actions are fine to keep for other plugins. Plugins that listen for Defib_Fix's `L4D2_OnSurvivorDeathModelCreated` forward keep working: the `defib` module fires it.

Memory patches are verified byte by byte before they are written and are restored when the plugin unloads.

Plugins are recognised by file name, plugin name and the cvars or commands they register, and patch sites already modified by another plugin are detected too. A plugin that hooks the same game functions under a different identity can't be detected. If you hit a bug, include the output of `sm plugins list` in the report: an unlisted conflict gets added to the list in the next release. There's no setting to bypass the check.

## Supported modes and limits

- **Supported:** co-op, realism, survival, and mutations based on them.
- **Not yet:** versus/scavenge with more than four players per team, and Windows servers.
- The engine limit is 32 clients; L4DToolZ recommends 31. "8+ players" means humans, and every survivor or infected bot also uses a slot.
- When every client slot is taken and a map spawns a scripted tank (The Sacrifice's train tank, for example), the `map_tank` module kicks a special-infected bot (a dead one if possible) to free a slot, then spawns the tank. Without this the map can't be finished.
- `target_replace` needs the optional Actions extension. With it, common infected, witches, smokers and boomers switch to the replacement when a bot and a player swap; there are no per-class settings.
- Players joining through the in-game lobby can only fill it to four (co-op). Players 5+ join by direct connect or the server browser after the reservation is removed (`l4d2mp_lobby`).

## Credits

This plugin is a consolidation. Almost all of its fixes were found and first written by the authors below; this project ports their work into one plugin with shared infrastructure. Each source file names the upstream plugin it came from, and [CREDITS.md](CREDITS.md) lists every upstream version and link.

| Module(s) | Original plugin | Author(s) |
|---|---|---|
| slots | [l4dmultislots](https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4dmultislots) | SwiftReal, MI 5, ururu, KhMaIBQ, HarryPotter |
| bot creation, lobby, AFK dead-bot, full-slot replace, upgrade pack, rescue vehicle, map tank, finale start, trigger flow, vocalize by model, transition info | 12 plugins from [L4D1_2-Plugins](https://github.com/fbef0102/L4D1_2-Plugins), maintained by HarryPotter (fbef0102) | HarryPotter with MicroLeo, Dragokas, Downtown1, MI 5, Forgetest, bullet28, V10, Silvers, sorallll, edshot99, CanadaRox, 洛琪, Shadowysn, ProdigySim, gabuch2, TBK Duy, IA/NanaNana (per-plugin list in CREDITS.md) |
| changelevel, mixed characters, target replace | [MoYu_Server_Stupid_Plugins](https://github.com/Target5150/MoYu_Server_Stupid_Plugins) | Forgetest (Target5150); changelevel also credits Lux |
| defib, survivor AFK, charger collision, witch target | [Left-4-fix](https://github.com/LuxLuma/Left-4-fix) | Lux (LuxLuma) |
| command buffer, ladder crash patch | Command and ConVar Buffer Overflow Fixer; Ladder Server Crash Patch | SilverShot and Peace-Maker |
| transition restore | Transition Restore Fix | sorallll |
| survivor identity | Survivor Identity Fix for 5+ Survivors | Merudo, Shadowysn |
| InputKill kick | InputKill Kick Prevention | Shadowysn |
| game API library (runtime dependency; includes vendored for building) | [Left 4 DHooks Direct](https://forums.alliedmods.net/showthread.php?t=321696) | SilverShot and contributors |
| client limit, lobby control (runtime dependency) | [L4DToolZ](https://github.com/lakwsh/l4dtoolz) | lakwsh, ivailosp |
| research | [8+ Survivors in Coop guide](https://github.com/fbef0102/Game-Private_Plugin/tree/main/Tutorial_%E6%95%99%E5%AD%B8%E5%8D%80/English/Game/L4D2/8%2B_Survivors_In_Coop) | HarryPotter (fbef0102) |

If you find a bug in a fix, please check whether the upstream plugin has fixed it too; improvements should go back to the original authors where they apply.

## License

GPL-3.0-or-later; see [LICENSE](LICENSE). The upstream plugins are GPL-licensed, and SourceMod plugins are distributed under GPLv3 terms.
