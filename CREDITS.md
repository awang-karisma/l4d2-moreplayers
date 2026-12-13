# Credits and upstream sources

L4D2 More Players ports the plugins below into one plugin. Authors are copied from each plugin's `myinfo` block in the upstream release archives (downloaded 2026-12-12/13). Each ported source file in `scripting/l4d2mp/` starts with a header naming the upstream plugin, version, authors and URL, and keeps the upstream copyright notices.

When updating a module from a newer upstream version, update its row here and its file header.

## Ported plugins

| Module id | Upstream plugin | Version ported | Author(s) | Source |
|---|---|---|---|---|
| `slots` | l4dmultislots | 7.4 (2026-04-16) | SwiftReal, MI 5, ururu, KhMaIBQ, HarryPotter | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4dmultislots |
| `slots` (bot creation) | l4d_CreateSurvivorBot | 1.0h (2024-12-13) | MicroLeo (port by Dragokas), Harry | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_CreateSurvivorBot |
| `lobby` | l4d_unreservelobby | 1.7h (2025-05-12) | Downtown1, Harry | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_unreservelobby |
| `afk_deadbot` | l4dafkfix_deadbot | 1.0h | MI 5, HarryPotter | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4dafkfix_deadbot |
| `full_slot_replace` | l4d_full_slot_bot_replace_fix | 1.1h (2025-11-08) | Forgetest, Harry | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_full_slot_bot_replace_fix |
| `upgrade_pack` | l4d_both_fixUpgradePack | 1.0h (2024-03-27) | bullet28, V10, Silvers, Harry | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_both_fixUpgradePack |
| `rescue_vehicle` | l4d2_rescue_vehicle_multi | 1.2h (2026-08-04) | sorallll, edshot99, V10, CanadaRox, Harry | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_rescue_vehicle_multi |
| `map_tank` | l4d2_maptankfix | 1.6 (2026-10-25) | 洛琪, Harry | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_maptankfix |
| `map_tank` (tank spawn path) | spawn_infected_nolimit | 1.6h (2026-07-23) | Shadowysn, ProdigySim (Major Windows Fix), Harry | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/spawn_infected_nolimit |
| `finale_start` | l4d_forcefinalestart_fix | 1.0 (2026-10-24) | Harry | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_forcefinalestart_fix |
| `trigger_flow` | l4d2_trigger_flow_fix | 1.0h (2026-01-27) | gabuch2, Harry | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_trigger_flow_fix |
| `vocalize_model` | l4d2_vocalizebasedmodel | 1.0h (2026-01-27) | TBK Duy, Harry | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_vocalizebasedmodel |
| `transition_info` | l4d2_transition_info_fix | 1.0.2 (2024-12-30) | IA/NanaNana | https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_transition_info_fix |
| `changelevel` | l4d2_fix_changelevel | 1.3 | Lux (for "l4d2_changelevel"), Forgetest | https://github.com/Target5150/MoYu_Server_Stupid_Plugins/tree/master/The%20Last%20Stand/l4d2_fix_changelevel |
| `character_mixed` | l4d2_fix_character_mixed | 1.7.1 | Forgetest | https://github.com/Target5150/MoYu_Server_Stupid_Plugins/tree/master/The%20Last%20Stand/l4d2_fix_character_mixed |
| `target_replace` | l4d_fix_target_replace | 1.3 | Forgetest | https://github.com/Target5150/MoYu_Server_Stupid_Plugins/tree/master/The%20Last%20Stand/l4d_fix_target_replace |
| `defib` | Defib Fix | 2.0.1 | Lux | https://forums.alliedmods.net/showthread.php?t=315483 |
| `survivor_afk` | Survivor AFK Fix | 1.0.4 | Lux | https://forums.alliedmods.net/showthread.php?t=326742 |
| `charger_collision` | Charger Collision patch | 2.0.1 | Lux | https://forums.alliedmods.net/showthread.php?t=315482 |
| `witch_target` | Witch Target patch | 1.4 | Lux | https://github.com/LuxLuma/Left-4-fix/tree/master/left%204%20fix/witch/witch_target_patch |
| `command_buffer` | Command and ConVar Buffer Overflow Fixer | 2.11 | SilverShot and Peace-Maker | https://forums.alliedmods.net/showthread.php?t=309656 |
| `ladder_patch` | Ladder Server Crash Patch Fix | 1.1 | SilverShot and Peace-Maker | https://forums.alliedmods.net/showthread.php?t=336298 |
| `transition_restore` | Transition Restore Fix | 1.2.5 | sorallll | https://forums.alliedmods.net/showthread.php?t=336287 |
| `survivor_identity` | Survivor Identity Fix for 5+ Survivors | 1.7b | Merudo, Shadowysn | https://forums.alliedmods.net/showpost.php?p=2718792&postcount=36 |
| `inputkill` | InputKill Kick Prevention | 1.0 | Shadowysn | https://forums.alliedmods.net/showthread.php?t=332860 |

## Code and data used without porting a whole plugin

| What | From | Author(s) | Used for |
|---|---|---|---|
| `left4dhooks.inc` and companion includes (vendored, pinned at 1.175), and its gamedata in `tools/reference/` | [Left 4 DHooks Direct](https://forums.alliedmods.net/showthread.php?t=321696) | SilverShot and Left4DHooks contributors | Building against the Left4DHooks API; the gamedata overlap check in `make check` |
| `gamedatawrapper.inc` helpers | [MoYu_Server_Stupid_Plugins](https://github.com/Target5150/MoYu_Server_Stupid_Plugins/tree/master/include/%40Forgetest) | Forgetest | Inlined into `core/gamedata.sp` |
| `actions.inc` (optional build include) | [Actions extension](https://forums.alliedmods.net/showthread.php?t=336374) | BHaType | Optional `target_replace` module |

## Runtime dependencies (not bundled)

| Project | Author(s) | Link |
|---|---|---|
| L4DToolZ | lakwsh (fork of ivailosp's L4DToolZ) | https://github.com/lakwsh/l4dtoolz |
| Left 4 DHooks Direct (required) | SilverShot and contributors | https://forums.alliedmods.net/showthread.php?t=321696 |
| Actions (optional) | BHaType | https://forums.alliedmods.net/showthread.php?t=336374 |
| SourceMod, Metamod:Source | AlliedModders | https://www.sourcemod.net/ |

## Research

The list of required fixes follows HarryPotter's [8+ Survivors in Coop guide](https://github.com/fbef0102/Game-Private_Plugin/tree/main/Tutorial_%E6%95%99%E5%AD%B8%E5%8D%80/English/Game/L4D2/8%2B_Survivors_In_Coop) (updated 2026-10-24).

## License notes

The fbef0102 and Target5150 repositories are GPL-3.0. The Lux and SilverShot/Peace-Maker sources carry GPL notices in their headers. Three sources state no license: Survivor Identity Fix (Merudo, Shadowysn), InputKill Kick Prevention (Shadowysn) and Transition Restore Fix (sorallll). No license is stated in their source. They were published as SourceMod plugins, which are distributed under GPLv3 terms, and are ported as published; their authors are credited above and in each module's file header.
