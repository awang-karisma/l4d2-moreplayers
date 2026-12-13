# Changelog

All notable changes to this project are documented here. Versions follow
[Semantic Versioning](https://semver.org/).

Each release's section is generated from the Conventional Commits it contains
(see `.releaserc.json`); don't edit this file by hand. Releases are added above
the development history, which records the milestones built before 0.1.0.

Each module tracks one upstream plugin version; see [CREDITS.md](CREDITS.md) for authors
and links. An upstream sync is committed as `feat(<module>): sync with <plugin> <version>`.

## Development history before 0.1.0

The three milestones below were built before releases were automated and were never
published on their own; 0.1.0 is the first release and contains all of them. Their
notes are kept here because they record the upstream version each module was ported from.

### M3: Map, finale and transition fixes (2026-12-13)

#### Added
- Modules and the upstream versions they track:
  - `rescue_vehicle`: l4d2_rescue_vehicle_multi 1.2h (co-op part only).
  - `trigger_flow`: l4d2_trigger_flow_fix 1.0h.
  - `vocalize_model`: l4d2_vocalizebasedmodel 1.0h.
  - `finale_start`: l4d_forcefinalestart_fix 1.0.
  - `changelevel`: l4d2_fix_changelevel 1.3.
  - `transition_info`: l4d2_transition_info_fix 1.0.2 (needs `changelevel`).
  - `character_mixed`: l4d2_fix_character_mixed 1.7.1.
  - `map_tank`: l4d2_maptankfix 1.6 + the tank spawn path of spawn_infected_nolimit 1.6h.
  - `target_replace`: l4d_fix_target_replace 1.3. Optional: needs the Actions extension.
- Conflict guard entries for all ten upstream plugins, including spawn_infected_nolimit.

#### Fixed
- Per-entity hooks now also cover entities the first map created before the modules
  were enabled (map-placed defibrillators, finale triggers, radios, zombie spawners).

### M2: Stability fixes (2026-12-13)

#### Added
- Verified memory patches: bytes are checked before writing, an already-patched site
  is reported as a conflict, and every patch is restored on unload.
- Modules and the upstream versions they track:
  - `command_buffer`: Command and ConVar Buffer Overflow Fixer 2.11.
  - `ladder_patch`: Ladder Server Crash Patch Fix 1.1.
  - `inputkill`: InputKill Kick Prevention 1.0.
  - `transition_restore`: Transition Restore Fix 1.2.5.
  - `defib`: Defib Fix 2.0.1 (still fires `L4D2_OnSurvivorDeathModelCreated`).
  - `upgrade_pack`: l4d_both_fixUpgradePack 1.0h.
  - `charger_collision`: Charger Collision patch 2.0.1.
  - `witch_target`: Witch Target patch 1.4.
- `sm_l4d2mp_status` shows the number of memory patches applied.
- Conflict guard: the M2 upstream plugins, plus `l4d2_upgradepackfix` and `l4d2_upgrade_block`.

### M1: Playable 8-player co-op (2026-12-13)

#### Added
- Core: configuration frozen at server start, L4DToolZ setup (`sv_maxplayers`,
  `sv_visiblemaxplayers`, slot budget check), Left4DHooks version check, conflict guard,
  module registry and `sm_l4d2mp_status`.
- Modules and the upstream versions they track:
  - `slots`: l4dmultislots 7.4 + l4d_CreateSurvivorBot 1.0h.
  - `lobby`: l4d_unreservelobby 1.7h.
  - `afk_deadbot`: l4dafkfix_deadbot 1.0h.
  - `survivor_afk`: Survivor AFK Fix 1.0.4.
  - `survivor_identity`: Survivor Identity Fix for 5+ Survivors 1.7b.
  - `full_slot_replace`: l4d_full_slot_bot_replace_fix 1.1h.
- Commands `!join`/`!js` and `sm_l4d2mp_addbot`.

