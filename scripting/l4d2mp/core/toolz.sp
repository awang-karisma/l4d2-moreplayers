/*
 * core/toolz.sp: player cap through L4DToolZ (lakwsh), and the slot budget.
 *
 * - The human cap belongs to the server operator: sv_maxplayers (L4DToolZ) and
 *   sv_visiblemaxplayers are set in server.cfg, never by this plugin. One owner
 *   for each setting avoids two configs disagreeing, and server.cfg is executed
 *   even while an empty server hibernates, so the cap applies from boot.
 * - Never touches sv_setmax: it must be a launch argument (+sv_setmax 31), and
 *   MaxClients can't change until the next map anyway.
 * - After each map's configs (server.cfg has run by then), warns once per map if
 *   sv_maxplayers isn't set, if sv_visiblemaxplayers disagrees with it, or if
 *   MaxClients can't hold every human, a worst case of every survivor slot being a
 *   bot, and 8 for special infected, the tank and spare. None of these is fatal.
 *
 * Whether L4DToolZ is loaded at all is checked earlier, in core/deps.sp.
 */

#define TOOLZ_INFECTED_RESERVE 8
#define TOOLZ_UNKNOWN          -2  // sv_maxplayers is a command in this L4DToolZ build

// sv_maxplayers: -1 = not set (the game's own cap applies), TOOLZ_UNKNOWN if unreadable.
int Toolz_GetMaxPlayers()
{
	ConVar cvar = FindConVar("sv_maxplayers");
	return cvar != null ? cvar.IntValue : TOOLZ_UNKNOWN;
}

static int Toolz_GetVisibleMaxPlayers()
{
	ConVar cvar = FindConVar("sv_visiblemaxplayers");
	return cvar != null ? cvar.IntValue : -1;
}

// Humans counted in the slot budget. Without a usable sv_maxplayers, the co-op cap of 4.
static int Toolz_BudgetHumans()
{
	int max = Toolz_GetMaxPlayers();
	return max >= 0 ? max : 4;
}

static int Toolz_RequiredSlots()
{
	return Toolz_BudgetHumans() + MP_Config_GetInt("l4d2mp_survivor_limit") + TOOLZ_INFECTED_RESERVE;
}

// From OnConfigsExecuted, every map (server.cfg has run).
void Toolz_Check()
{
	int max = Toolz_GetMaxPlayers();
	int visible = Toolz_GetVisibleMaxPlayers();

	if (max == -1)
	{
		MP_LogOncePerMap("toolz", "unset",
			"sv_maxplayers is not set, so the game's own cap applies (4 humans in co-op). Add \"sv_maxplayers <humans>\" to server.cfg.");
	}
	else if (max >= 0 && visible >= 0 && visible != max)
	{
		MP_LogOncePerMap("toolz", "visible",
			"sv_visiblemaxplayers is %d but sv_maxplayers is %d; the server browser shows a different cap than the real one. Set both to the same value in server.cfg, or remove sv_visiblemaxplayers.",
			visible, max);
	}

	int required = Toolz_RequiredSlots();
	if (MaxClients < required)
	{
		MP_LogOncePerMap("toolz", "budget",
			"MaxClients is %d but up to %d slots can be needed (%d players + %d survivors + %d infected/spare). Raise +sv_setmax (max 31), or lower sv_maxplayers or l4d2mp_survivor_limit.",
			MaxClients, required, Toolz_BudgetHumans(), MP_Config_GetInt("l4d2mp_survivor_limit"), TOOLZ_INFECTED_RESERVE);
	}
}

// sm_l4d2mp_status lines:
//   l4d2mp toolz ok sv_maxplayers=8 sv_visiblemaxplayers=-1
//   l4d2mp slots maxclients=31 required=24 ok
void Toolz_PrintStatus(int client)
{
	int max = Toolz_GetMaxPlayers();
	int visible = Toolz_GetVisibleMaxPlayers();

	if (max == TOOLZ_UNKNOWN)
	{
		ReplyToCommand(client, "l4d2mp toolz ok sv_maxplayers=? sv_visiblemaxplayers=%d", visible);
	}
	else
	{
		char state[16];
		if (max < 0)
		{
			strcopy(state, sizeof(state), "unset");
		}
		else if (visible >= 0 && visible != max)
		{
			strcopy(state, sizeof(state), "mismatch");
		}
		else
		{
			strcopy(state, sizeof(state), "ok");
		}
		ReplyToCommand(client, "l4d2mp toolz %s sv_maxplayers=%d sv_visiblemaxplayers=%d", state, max, visible);
	}

	int required = Toolz_RequiredSlots();
	ReplyToCommand(client, "l4d2mp slots maxclients=%d required=%d %s", MaxClients, required, MaxClients >= required ? "ok" : "low");
}
