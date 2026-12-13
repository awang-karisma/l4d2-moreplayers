/*
 * core/conflicts.sp: the conflict guard (D8).
 *
 * If any plugin that this one replaces, or any other survivor, slot or lobby
 * manager, is loaded, l4d2_moreplayers refuses to run and lists every match. A
 * partial mix is never supported, and there is deliberately no override setting:
 * a false positive is fixed in this list, not bypassed locally.
 *
 * Signals, cheapest first:
 *   file name     GetPluginFilename basename without .smx, case-insensitive
 *   plugin name   myinfo name, case-insensitive exact match
 *   markers       a cvar, console command or library the plugin registers; these
 *                 catch renamed files, forks and bundles
 *   patched bytes core/patch.sp reports a patch site that already holds our
 *                 replacement bytes (MP_Guard_ReportPrepatched)
 *
 * When it runs:
 *   OnAllPluginsLoaded  Guard_CheckAtStart: log one line per match (plugin file
 *                       and reason), then SetFailState naming the files;
 *                       nothing has been enabled yet.
 *   OnMapStart (later)  Guard_CheckMidSession: log the matches and unload this
 *                       plugin; OnPluginEnd restores patches and cvars.
 *
 * Maintenance rules (tools/check_gamedata.py enforces the first two):
 *   - Every registered module has at least one "replaced" entry.
 *   - A marker must not be a name this plugin registers itself (sm_join is
 *     registered by both l4dmultislots and our slots module, so it can't be one).
 *   - Every entry has a comment with its source link and the date it was confirmed.
 */

enum
{
	Guard_Category,   // "replaced", "incompatible" or "allowed"
	Guard_File,       // .smx basename without extension
	Guard_Name,       // myinfo name
	Guard_Cvar,       // marker cvar ("" = none)
	Guard_Command,    // marker command ("" = none)
	Guard_Library,    // marker library ("" = none)
	Guard_Target,     // replaced: module id; incompatible: short reason
	Guard_FieldCount
}

static const char g_Guard_Entries[][Guard_FieldCount][64] =
{
	// --- replaced: upstream plugins built into a module -------------------------------
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4dmultislots (7.4), confirmed 2026-12-13
	{ "replaced", "l4dmultislots", "[L4D(2)] MultiSlots Improved", "l4d_multislots_max_survivors", "sm_muladdbot", "l4dmultislots", "slots" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_CreateSurvivorBot (1.0h), confirmed 2026-12-13
	{ "replaced", "l4d_CreateSurvivorBot", "[L4D1 & L4D2] CreateSurvivorBot", "", "", "l4d_CreateSurvivorBot", "slots" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_unreservelobby (1.7h), confirmed 2026-12-13
	{ "replaced", "l4d_unreservelobby", "L4D1/2 Remove Lobby Reservation", "l4d_unreservelobby_full", "sm_unreserve", "", "lobby" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4dafkfix_deadbot (1.0h), confirmed 2026-12-13; registers no cvar or command
	{ "replaced", "l4dafkfix_deadbot", "[L4D2] 4+ Survivor Afk dead bot Fix", "", "", "", "afk_deadbot" },
	// https://forums.alliedmods.net/showthread.php?t=326742 (1.0.4), confirmed 2026-12-13
	{ "replaced", "survivor_afk_fix", "[L4D2]Survivor_AFK_Fix", "survivor_afk_fix_ver", "sm_afktest", "", "survivor_afk" },
	// https://forums.alliedmods.net/showpost.php?p=2718792&postcount=36 (1.7b), confirmed 2026-12-13
	{ "replaced", "l4d_survivor_identity_fix", "[L4D1/2] Survivor Identity Fix for 5+ Survivors", "l4d_survivor_identity_fix_version", "", "", "survivor_identity" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_full_slot_bot_replace_fix (1.1h), confirmed 2026-12-13
	{ "replaced", "l4d_full_slot_bot_replace_fix", "[L4D1/2] Fix No Bot Replace Bot", "l4d_full_slot_bot_replace_fix_enable", "", "", "full_slot_replace" },
	// https://forums.alliedmods.net/showthread.php?t=309656 (2.11), confirmed 2026-12-13 against the upstream source
	{ "replaced", "command_buffer", "[ANY] Command and ConVar - Buffer Overflow Fixer", "command_buffer_version", "", "", "command_buffer" },
	// https://forums.alliedmods.net/showthread.php?t=336298 (1.1), confirmed 2026-12-13 against the upstream source
	{ "replaced", "l4d2_ladder_patch", "[L4D2] Ladder Server Crash - Patch Fix", "l4d2_ladder_patch_version", "", "", "ladder_patch" },
	// https://forums.alliedmods.net/showthread.php?t=332860 (1.0), confirmed 2026-12-13 against the upstream source
	{ "replaced", "l4d2_client_inputkill_prevention", "[L4D2] InputKill Kick Prevention", "sm_inputkill_kick_version", "", "", "inputkill" },
	// https://forums.alliedmods.net/showthread.php?t=336287 (1.2.5), confirmed 2026-12-13 against the upstream source
	{ "replaced", "transition_restore_fix", "Transition Restore Fix", "transition_restore_fix_version", "", "", "transition_restore" },
	// https://forums.alliedmods.net/showthread.php?t=315483 (2.0.1), confirmed 2026-12-13 against the upstream source
	{ "replaced", "Defib_Fix", "[L4D2]Defib_Fix", "defib_fix_version", "", "Defib_Fix", "defib" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_both_fixUpgradePack (1.0h), confirmed 2026-12-13 against the upstream source
	{ "replaced", "l4d_both_fixUpgradePack", "Upgrade Pack Fixes", "l4d_both_fixUpgradePack_denied_sound", "", "", "upgrade_pack" },
	// https://forums.alliedmods.net/showthread.php?t=315482 (2.0.1), confirmed 2026-12-13 against the upstream source
	{ "replaced", "Charger_Collision_patch", "[L4D2]Charger_Collision_Patch", "charger_collision_patch_version", "", "", "charger_collision" },
	// https://github.com/LuxLuma/Left-4-fix/tree/master/left%204%20fix/witch/witch_target_patch (1.4), confirmed 2026-12-13 against the upstream source
	{ "replaced", "Witch_Target_patch", "[L4D1/2]Witch_Target_Patch", "witch_target_patch_version", "", "", "witch_target" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_rescue_vehicle_multi (1.2h), confirmed 2026-12-13 against the upstream source; registers no cvar or command
	{ "replaced", "l4d2_rescue_vehicle_multi", "Finale rescue vehicle fix for 5+ survivors", "", "", "", "rescue_vehicle" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_trigger_flow_fix (1.0h), confirmed 2026-12-13 against the upstream source
	{ "replaced", "l4d2_trigger_flow_fix", "Survivor Set Trigger Fix", "sm_l4d2_survivorsetfix_version", "", "", "trigger_flow" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_vocalizebasedmodel (1.0h), confirmed 2026-12-13 against the upstream source; registers no cvar or command
	{ "replaced", "l4d2_vocalizebasedmodel", "Voice based on model", "", "", "", "vocalize_model" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_forcefinalestart_fix (1.0), confirmed 2026-12-13 against the upstream source
	{ "replaced", "l4d_forcefinalestart_fix", "l4d_forcefinalestart_fix", "l4d_forcefinalestart_fix_version", "", "", "finale_start" },
	// https://github.com/Target5150/MoYu_Server_Stupid_Plugins/tree/master/The%20Last%20Stand/l4d2_fix_changelevel (1.3), confirmed 2026-12-13 against the upstream source; registers no cvar or command
	{ "replaced", "l4d2_fix_changelevel", "[L4D2] Fix Changelevel", "", "", "", "changelevel" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_transition_info_fix (1.0.2), confirmed 2026-12-13 against the upstream source
	{ "replaced", "l4d2_transition_info_fix", "Transition Info Fix", "l4d2_transition_info_fix_version", "", "", "transition_info" },
	// https://github.com/Target5150/MoYu_Server_Stupid_Plugins/tree/master/The%20Last%20Stand/l4d2_fix_character_mixed (1.7.1), confirmed 2026-12-13 against the upstream source; registers no cvar or command
	{ "replaced", "l4d2_fix_character_mixed", "[L4D2] Fix Mixed Characters", "", "", "", "character_mixed" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_maptankfix (1.6), confirmed 2026-12-13 against the upstream source
	{ "replaced", "l4d2_maptankfix", "[L4D1/2] 地图机关tank生成修复", "l4d2_maptankfix_enable", "", "", "map_tank" },
	// https://github.com/fbef0102/L4D1_2-Plugins/tree/master/spawn_infected_nolimit (1.6h), confirmed 2026-12-13 against the upstream source; only its tank spawn path is built in, but l4d2_maptankfix needs it
	{ "replaced", "spawn_infected_nolimit", "[L4D1/2] Manual-Spawn Special Infected", "sm_spawn_infected_nolimit_version", "sm_dzspawn", "spawn_infected_nolimit", "map_tank" },
	// https://github.com/Target5150/MoYu_Server_Stupid_Plugins/tree/master/The%20Last%20Stand/l4d_fix_target_replace (1.3), confirmed 2026-12-13 against the upstream source
	{ "replaced", "l4d_fix_target_replace", "[L4D & 2] Fix Target Replace", "l4d_fix_target_replace_smoker", "", "", "target_replace" },

	// --- incompatible: other survivor, slot, lobby and character managers ------------
	// https://github.com/lakwsh/l4d2_rmc/blob/main/l4d2_rmc.sp (2.2.1), confirmed 2026-12-13.
	// Its myinfo name "[L4D2] Multiplayer" is too generic to match on.
	{ "incompatible", "l4d2_rmc", "", "rmc_defaultslots", "", "", "another lobby and slot manager" },
	// https://github.com/lakwsh/l4d2_rmc/blob/main/l4d2_unreservelobby.sp (3.1.0), confirmed 2026-12-13
	{ "incompatible", "l4d2_unreservelobby", "[L4D2] Remove Lobby Reservation", "l4d_unreserve_full", "", "", "another lobby manager" },
	// ABM: A MultiSlots / SuperVersus Alternative, https://forums.alliedmods.net/showthread.php?t=291562.
	// File name abm.smx per the thread's attachment list and hosting guides, 2026-12-13.
	// Plugin name and cvars not confirmed (the forum refuses automated reads), so file name only.
	{ "incompatible", "abm", "", "", "", "", "another survivor and slot manager" },
	//
	// Other upgrade pack fixes; l4d_both_fixUpgradePack 1.0h refuses to run next to
	// them (its OnAllPluginsLoaded check in the upstream source, 2026-12-13). File name only.
	{ "incompatible", "l4d2_upgradepackfix", "", "", "", "", "another upgrade pack fix" },
	{ "incompatible", "l4d2_upgrade_block", "", "", "", "", "another upgrade pack fix" },
	//
	// Pending (listed by l4dmultislots and the 8+ survivors guide as conflicting, but not
	// yet confirmed against their source; add once file name, myinfo name and a marker
	// are verified by hand):
	//   bebop - additional coop players      https://forums.alliedmods.net/showthread.php?t=110210
	//   SuperVersus                          https://forums.alliedmods.net/showthread.php?p=830069
	//   [L4D & L4D2] Bots Control In Coop    https://forums.alliedmods.net/showthread.php?t=175060
	//   Character_manager (vs. survivor_identity) https://forums.alliedmods.net/showthread.php?t=309601

	// --- allowed: never reported; listed so they're never added above by mistake ------
	{ "allowed", "left4dhooks", "", "", "", "", "required dependency" },
	{ "allowed", "sourcescramble", "", "", "", "", "extension, may stay for other plugins" },
	{ "allowed", "actions", "", "", "", "", "extension, optional for target_replace" },
};

static ArrayList g_Guard_Prepatched;  // names of patch sites another plugin already patched
static bool g_Guard_Unloading;

// Called by core/patch.sp while modules are set up (before Guard_CheckAtStart).
stock void MP_Guard_ReportPrepatched(const char[] patchName)
{
	if (g_Guard_Prepatched == null)
	{
		g_Guard_Prepatched = new ArrayList(ByteCountToCells(64));
	}
	if (g_Guard_Prepatched.FindString(patchName) == -1)
	{
		g_Guard_Prepatched.PushString(patchName);
	}
}

void Guard_CheckAtStart()
{
	ArrayList lines = new ArrayList(ByteCountToCells(256));
	char names[512];
	int count = Guard_FindConflicts(lines, names, sizeof(names));
	if (count > 0)
	{
		// One log line per conflict, naming the plugin file, then a short
		// SetFailState reason for "sm plugins list".
		MP_LogError("guard", "Refusing to start: %d conflicting plugin(s) loaded. Remove them and restart the server:", count);
		Guard_LogLines(lines);
		delete lines;
		SetFailState("conflicting plugins loaded: %s. Remove them and restart the server (details in the lines above).", names);
	}
	delete lines;
}

void Guard_CheckMidSession()
{
	if (g_Guard_Unloading)
	{
		return;
	}

	ArrayList lines = new ArrayList(ByteCountToCells(256));
	char names[512];
	int count = Guard_FindConflicts(lines, names, sizeof(names));
	if (count == 0)
	{
		delete lines;
		return;
	}

	g_Guard_Unloading = true;

	MP_LogError("guard", "%d conflicting plugin(s) loaded while the server was running:", count);
	Guard_LogLines(lines);
	delete lines;
	MP_LogError("guard", "Unloading l4d2_moreplayers. Remove the plugins above and restart the server.");

	// Runs on the next frame, outside this callback. OnPluginEnd then restores
	// patches and cvars.
	char file[PLATFORM_MAX_PATH];
	GetPluginFilename(null, file, sizeof(file));
	ServerCommand("sm plugins unload \"%s\"", file);
}

static void Guard_LogLines(ArrayList lines)
{
	char line[256];
	for (int i = 0; i < lines.Length; i++)
	{
		lines.GetString(i, line, sizeof(line));
		MP_LogError("guard", "  %s", line);
	}
}

// Pushes one line per conflict into `lines`, and appends a short name for each to
// `names` (comma-separated, for the SetFailState reason). Returns the count.
//
// Line formats:
//   survivor_afk_fix.smx: built into l4d2_moreplayers (module survivor_afk)
//   l4d2_rmc.smx: another lobby and slot manager; can't run alongside l4d2_moreplayers
//   unknown plugin registering cvar X, probably a renamed survivor_afk_fix.smx: built into ...
//   unknown plugin that already applied memory patch ladder_patch:chase_victim, probably a renamed l4d2_ladder_patch.smx: built into ...
static int Guard_FindConflicts(ArrayList lines, char[] names, int maxlen)
{
	names[0] = '\0';

	bool matched[sizeof(g_Guard_Entries)];
	char path[PLATFORM_MAX_PATH], base[PLATFORM_MAX_PATH], name[128], line[256], why[128], who[96];

	Handle self = GetMyHandle();
	Handle iter = GetPluginIterator();
	while (MorePlugins(iter))
	{
		Handle plugin = ReadPlugin(iter);
		if (plugin == self)
		{
			continue;
		}

		GetPluginFilename(plugin, path, sizeof(path));
		Guard_Basename(path, base, sizeof(base));
		if (!GetPluginInfo(plugin, PlInfo_Name, name, sizeof(name)))
		{
			name[0] = '\0';
		}

		for (int i = 0; i < sizeof(g_Guard_Entries); i++)
		{
			if (matched[i] || StrEqual(g_Guard_Entries[i][Guard_Category], "allowed"))
			{
				continue;
			}

			bool byFile = StrEqual(base, g_Guard_Entries[i][Guard_File], false);
			bool byName = name[0] != '\0' && g_Guard_Entries[i][Guard_Name][0] != '\0'
				&& StrEqual(name, g_Guard_Entries[i][Guard_Name], false);
			if (!byFile && !byName)
			{
				continue;
			}

			matched[i] = true;
			Guard_FormatWhy(i, why, sizeof(why));
			FormatEx(line, sizeof(line), "%s: %s", path, why);
			lines.PushString(line);
			Guard_AddName(names, maxlen, path);
		}
	}
	delete iter;

	// Markers catch what file and plugin names missed: renamed files, forks, bundles.
	char marker[96];
	for (int i = 0; i < sizeof(g_Guard_Entries); i++)
	{
		if (matched[i] || StrEqual(g_Guard_Entries[i][Guard_Category], "allowed"))
		{
			continue;
		}

		if (g_Guard_Entries[i][Guard_Cvar][0] != '\0' && FindConVar(g_Guard_Entries[i][Guard_Cvar]) != null)
		{
			FormatEx(marker, sizeof(marker), "cvar %s", g_Guard_Entries[i][Guard_Cvar]);
		}
		else if (g_Guard_Entries[i][Guard_Command][0] != '\0' && CommandExists(g_Guard_Entries[i][Guard_Command]))
		{
			FormatEx(marker, sizeof(marker), "command %s", g_Guard_Entries[i][Guard_Command]);
		}
		else if (g_Guard_Entries[i][Guard_Library][0] != '\0' && LibraryExists(g_Guard_Entries[i][Guard_Library]))
		{
			FormatEx(marker, sizeof(marker), "library %s", g_Guard_Entries[i][Guard_Library]);
		}
		else
		{
			continue;
		}

		matched[i] = true;
		Guard_FormatWhy(i, why, sizeof(why));
		FormatEx(line, sizeof(line), "unknown plugin registering %s, probably a renamed %s.smx: %s", marker, g_Guard_Entries[i][Guard_File], why);
		lines.PushString(line);
		FormatEx(who, sizeof(who), "a renamed %s.smx", g_Guard_Entries[i][Guard_File]);
		Guard_AddName(names, maxlen, who);
	}

	// A patch site that already holds our bytes. Skipped when the plugin that patched
	// it was already found above; otherwise it is the only sign of that plugin.
	if (g_Guard_Prepatched != null)
	{
		char patch[64], module[32];
		for (int p = 0; p < g_Guard_Prepatched.Length; p++)
		{
			g_Guard_Prepatched.GetString(p, patch, sizeof(patch));
			strcopy(module, sizeof(module), patch);
			int colon = FindCharInString(module, ':');
			if (colon != -1)
			{
				module[colon] = '\0';
			}

			int entry = -1;
			bool explained = false;
			for (int i = 0; i < sizeof(g_Guard_Entries); i++)
			{
				if (StrEqual(g_Guard_Entries[i][Guard_Category], "replaced")
					&& StrEqual(g_Guard_Entries[i][Guard_Target], module))
				{
					if (entry == -1)
					{
						entry = i;
					}
					if (matched[i])
					{
						explained = true;
					}
				}
			}
			if (explained)
			{
				continue;
			}

			if (entry != -1)
			{
				Guard_FormatWhy(entry, why, sizeof(why));
				FormatEx(line, sizeof(line), "unknown plugin that already applied memory patch %s, probably a renamed %s.smx: %s", patch, g_Guard_Entries[entry][Guard_File], why);
				FormatEx(who, sizeof(who), "a renamed %s.smx", g_Guard_Entries[entry][Guard_File]);
			}
			else
			{
				FormatEx(line, sizeof(line), "unknown plugin that already applied memory patch %s (module %s)", patch, module);
				FormatEx(who, sizeof(who), "an unknown plugin patching %s", module);
			}
			lines.PushString(line);
			Guard_AddName(names, maxlen, who);
		}
	}

	return lines.Length;
}

static void Guard_FormatWhy(int entry, char[] buffer, int maxlen)
{
	if (StrEqual(g_Guard_Entries[entry][Guard_Category], "replaced"))
	{
		FormatEx(buffer, maxlen, "built into l4d2_moreplayers (module %s)", g_Guard_Entries[entry][Guard_Target]);
	}
	else
	{
		FormatEx(buffer, maxlen, "%s; can't run alongside l4d2_moreplayers", g_Guard_Entries[entry][Guard_Target]);
	}
}

// Appends ", name" to the comma-separated list, once per name.
static void Guard_AddName(char[] names, int maxlen, const char[] name)
{
	if (StrContains(names, name, false) != -1)
	{
		return;
	}
	if (names[0] != '\0')
	{
		StrCat(names, maxlen, ", ");
	}
	StrCat(names, maxlen, name);
}

// "disabled/foo/Bar.smx" -> "Bar"
static void Guard_Basename(const char[] path, char[] buffer, int maxlen)
{
	int start = FindCharInString(path, '/', true) + 1;
	int backslash = FindCharInString(path, '\\', true) + 1;
	if (backslash > start)
	{
		start = backslash;
	}

	strcopy(buffer, maxlen, path[start]);

	int len = strlen(buffer);
	if (len > 4 && StrEqual(buffer[len - 4], ".smx", false))
	{
		buffer[len - 4] = '\0';
	}
}
