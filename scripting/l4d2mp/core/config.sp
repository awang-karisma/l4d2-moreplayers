/*
 * core/config.sp: plugin cvars, frozen once at server start (D11).
 *
 * Every l4d2mp_* setting is created through MP_Config_Create. The first
 * OnConfigsExecuted calls MP_Config_Freeze, which snapshots every value; modules
 * read the snapshot (MP_Config_GetInt and friends), never the live cvar. A later
 * change is only logged ("restart the server to apply") and listed as pending in
 * sm_l4d2mp_status. The change hook below only logs; it never applies anything.
 */

static ArrayList g_MP_Config_Cvars;    // ConVar handles, in creation order
static StringMap g_MP_Config_Frozen;   // name -> value at freeze time
static StringMap g_MP_Config_Warned;   // name -> value we last logged a reminder for
static bool g_MP_Config_IsFrozen;

// Game cvars this plugin changes (survivor_limit, sv_maxplayers, ...).
static StringMap g_MP_GameCvar_Original;  // name -> value before we first changed it
static StringMap g_MP_GameCvar_Wanted;    // name -> value we want
static ArrayList g_MP_GameCvar_Names;     // names, in the order they were first set

void MP_Config_Init()
{
	g_MP_Config_Cvars = new ArrayList();
	g_MP_Config_Frozen = new StringMap();
	g_MP_Config_Warned = new StringMap();

	g_MP_GameCvar_Original = new StringMap();
	g_MP_GameCvar_Wanted = new StringMap();
	g_MP_GameCvar_Names = new ArrayList(ByteCountToCells(64));

	// User settings (README "Configuration"). Module enable switches
	// (l4d2mp_fix_<id>) are created by Modules_Register.
	MP_Config_Create("l4d2mp_enable", "1", "Master switch. 0 = load the plugin but enable no module.", true, 0.0, true, 1.0);
	MP_Config_Create("l4d2mp_max_players", "8", "Maximum human players. Applied to L4DToolZ sv_maxplayers and to sv_visiblemaxplayers.", true, 1.0, true, 31.0);
	MP_Config_Create("l4d2mp_survivor_limit", "8", "Maximum survivors (humans + bots). Players beyond this spectate.", true, 4.0, true, 31.0);
	MP_Config_Create("l4d2mp_min_survivors", "4", "Survivors present at round start; bots fill the gap. Surplus bots above this are removed.", true, 1.0, true, 31.0);
	MP_Config_Create("l4d2mp_lobby", "1", "0 = leave lobby reservation alone, 1 = remove it once the lobby is full, 2 = never reserve (L4DToolZ sv_force_unreserved).", true, 0.0, true, 2.0);
	MP_Config_Create("l4d2mp_extra_kits", "1", "Add one first-aid kit per survivor beyond four in the starting saferoom and when the finale starts.", true, 0.0, true, 1.0);
	MP_Config_Create("l4d2mp_spawn_loadout", "weapon_smg,weapon_pistol", "Comma-separated give names for a survivor spawned mid-round. Empty = nothing.");
	MP_Config_Create("l4d2mp_spawn_health", "80", "Permanent health of a survivor spawned mid-round.", true, 1.0, true, 100.0);
	MP_Config_Create("l4d2mp_spawn_temp_health", "20", "Temporary health of a survivor spawned mid-round.", true, 0.0, true, 100.0);
	MP_Config_Create("l4d2mp_spawn_invincible", "3.0", "Seconds of protection after a mid-round spawn (after survivors left the saferoom). 0 = off.", true, 0.0, true, 30.0);
	MP_Config_Create("l4d2mp_join_command", "1", "Allow spectators to use !join / !js.", true, 0.0, true, 1.0);
	MP_Config_Create("l4d2mp_bot_items_drop", "1", "When a surplus survivor bot is removed: 1 = drop its items on the floor, 0 = delete them.", true, 0.0, true, 1.0);
}

ConVar MP_Config_Create(const char[] name, const char[] defaultValue, const char[] description,
	bool hasMin = false, float min = 0.0, bool hasMax = false, float max = 0.0)
{
	char fullDescription[512];
	FormatEx(fullDescription, sizeof(fullDescription), "%s (read at server start; restart to apply changes)", description);

	ConVar cvar = CreateConVar(name, defaultValue, fullDescription, FCVAR_NOTIFY, hasMin, min, hasMax, max);
	g_MP_Config_Cvars.Push(cvar);
	cvar.AddChangeHook(MP_Config_OnChanged);
	return cvar;
}

void MP_Config_Freeze()
{
	char name[64], value[256];
	for (int i = 0; i < g_MP_Config_Cvars.Length; i++)
	{
		ConVar cvar = g_MP_Config_Cvars.Get(i);
		cvar.GetName(name, sizeof(name));
		cvar.GetString(value, sizeof(value));
		g_MP_Config_Frozen.SetString(name, value);
	}
	g_MP_Config_IsFrozen = true;
}

static void MP_Config_OnChanged(ConVar cvar, const char[] oldValue, const char[] newValue)
{
	if (!g_MP_Config_IsFrozen)
	{
		return;
	}

	char name[64], frozen[256], warned[256];
	cvar.GetName(name, sizeof(name));
	g_MP_Config_Frozen.GetString(name, frozen, sizeof(frozen));

	if (MP_Config_SameValue(newValue, frozen))
	{
		g_MP_Config_Warned.Remove(name);
		return;
	}

	if (g_MP_Config_Warned.GetString(name, warned, sizeof(warned)) && StrEqual(warned, newValue))
	{
		return;
	}
	g_MP_Config_Warned.SetString(name, newValue);

	MP_Log("config", "%s changed to \"%s\"; restart the server to apply (running with \"%s\")", name, newValue, frozen);
}

// "8" and "8.0" are the same setting; anything else compares as text.
static bool MP_Config_SameValue(const char[] a, const char[] b)
{
	if (StrEqual(a, b))
	{
		return true;
	}

	float fa, fb;
	int lenA = strlen(a), lenB = strlen(b);
	return lenA > 0 && lenB > 0
		&& StringToFloatEx(a, fa) == lenA
		&& StringToFloatEx(b, fb) == lenB
		&& fa == fb;
}

static void MP_Config_GetFrozenString(const char[] name, char[] buffer, int size)
{
	if (!g_MP_Config_IsFrozen)
	{
		MP_LogError("config", "%s read before the configuration was frozen (bug)", name);
	}

	if (!g_MP_Config_Frozen.GetString(name, buffer, size))
	{
		// Not frozen yet, or not registered through MP_Config_Create: fall back to the live value.
		ConVar cvar = FindConVar(name);
		if (cvar == null)
		{
			MP_LogError("config", "unknown setting %s (bug)", name);
			buffer[0] = '\0';
			return;
		}
		cvar.GetString(buffer, size);
	}
}

stock int MP_Config_GetInt(const char[] name)
{
	char value[64];
	MP_Config_GetFrozenString(name, value, sizeof(value));
	return StringToInt(value);
}

stock bool MP_Config_GetBool(const char[] name)
{
	return MP_Config_GetInt(name) != 0;
}

stock float MP_Config_GetFloat(const char[] name)
{
	char value[64];
	MP_Config_GetFrozenString(name, value, sizeof(value));
	return StringToFloat(value);
}

stock void MP_Config_GetString(const char[] name, char[] buffer, int size)
{
	MP_Config_GetFrozenString(name, buffer, size);
}

// sm_l4d2mp_status lines: "l4d2mp pending <cvar> <value> (running with <frozen>; restart to apply)"
void MP_Config_PrintPending(int client)
{
	if (!g_MP_Config_IsFrozen)
	{
		return;
	}

	char name[64], value[256], frozen[256];
	for (int i = 0; i < g_MP_Config_Cvars.Length; i++)
	{
		ConVar cvar = g_MP_Config_Cvars.Get(i);
		cvar.GetName(name, sizeof(name));
		cvar.GetString(value, sizeof(value));
		g_MP_Config_Frozen.GetString(name, frozen, sizeof(frozen));

		if (!MP_Config_SameValue(value, frozen))
		{
			ReplyToCommand(client, "l4d2mp pending %s %s (running with %s; restart to apply)", name, value, frozen);
		}
	}
}

// ----------------------------------------------------------------------------- game cvars
//
// Game cvars the plugin sets (never sv_setmax, sv_consistency, sv_steam_bypass or
// password/RCON cvars). The first value seen is remembered and restored in
// OnPluginEnd. MP_GameCvar_Reassert runs after every map's configs, so a server.cfg
// that sets the same cvar doesn't silently undo the frozen configuration.
// Cvars that don't exist (for example a missing L4DToolZ) are logged and skipped.

stock bool MP_GameCvar_Set(const char[] name, const char[] value)
{
	ConVar cvar = FindConVar(name);
	if (cvar == null)
	{
		MP_LogError("config", "game cvar %s not found; not setting it to %s", name, value);
		return false;
	}

	char current[256];
	cvar.GetString(current, sizeof(current));

	if (!g_MP_GameCvar_Original.ContainsKey(name))
	{
		g_MP_GameCvar_Original.SetString(name, current);
		g_MP_GameCvar_Names.PushString(name);
	}
	g_MP_GameCvar_Wanted.SetString(name, value);

	if (!StrEqual(current, value))
	{
		cvar.SetString(value, true);
	}
	return true;
}

stock bool MP_GameCvar_SetInt(const char[] name, int value)
{
	char buffer[16];
	IntToString(value, buffer, sizeof(buffer));
	return MP_GameCvar_Set(name, buffer);
}

stock void MP_GameCvar_Reassert()
{
	char name[64], wanted[256], current[256];
	for (int i = 0; i < g_MP_GameCvar_Names.Length; i++)
	{
		g_MP_GameCvar_Names.GetString(i, name, sizeof(name));
		ConVar cvar = FindConVar(name);
		if (cvar == null || !g_MP_GameCvar_Wanted.GetString(name, wanted, sizeof(wanted)))
		{
			continue;
		}
		cvar.GetString(current, sizeof(current));
		if (!StrEqual(current, wanted))
		{
			cvar.SetString(wanted, true);
		}
	}
}

stock void MP_GameCvar_RestoreAll()
{
	char name[64], original[256];
	for (int i = g_MP_GameCvar_Names.Length - 1; i >= 0; i--)
	{
		g_MP_GameCvar_Names.GetString(i, name, sizeof(name));
		ConVar cvar = FindConVar(name);
		if (cvar != null && g_MP_GameCvar_Original.GetString(name, original, sizeof(original)))
		{
			cvar.SetString(original, true);
		}
	}
}
