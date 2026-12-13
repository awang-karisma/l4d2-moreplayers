/*
 * core/toolz.sp: player cap through L4DToolZ (lakwsh), and the slot budget.
 *
 * - Applies l4d2mp_max_players to L4DToolZ's sv_maxplayers and to
 *   sv_visiblemaxplayers once, from the frozen configuration. If an operator
 *   changes sv_maxplayers by hand later the plugin doesn't fight it; status shows
 *   the mismatch.
 * - Never touches sv_setmax: it must be a launch argument (+sv_setmax 31), and
 *   MaxClients can't change until the next map anyway.
 * - Slot budget: MaxClients must cover every human, a worst case of every survivor
 *   slot being a bot, and 8 for special infected, the tank and spare. A shortfall
 *   is logged once per map and shown in status; it isn't fatal.
 *
 * Whether L4DToolZ is loaded at all is checked earlier, in core/deps.sp.
 */

#define TOOLZ_INFECTED_RESERVE 8

static int g_Toolz_MaxPlayers;

void Toolz_Apply()
{
	g_Toolz_MaxPlayers = MP_Config_GetInt("l4d2mp_max_players");

	if (FindConVar("sv_maxplayers") != null)
	{
		MP_GameCvar_SetInt("sv_maxplayers", g_Toolz_MaxPlayers);
	}
	else
	{
		// Registered as a console command by this L4DToolZ build: set it, but there's
		// no value to remember or restore.
		ServerCommand("sv_maxplayers %d", g_Toolz_MaxPlayers);
	}
	MP_GameCvar_SetInt("sv_visiblemaxplayers", g_Toolz_MaxPlayers);

	Toolz_CheckBudget();
}

void Toolz_OnMapStart()
{
	Toolz_CheckBudget();
}

static int Toolz_RequiredSlots()
{
	return MP_Config_GetInt("l4d2mp_max_players") + MP_Config_GetInt("l4d2mp_survivor_limit") + TOOLZ_INFECTED_RESERVE;
}

static void Toolz_CheckBudget()
{
	int required = Toolz_RequiredSlots();
	if (MaxClients < required)
	{
		MP_LogOncePerMap("toolz", "budget",
			"MaxClients is %d but up to %d slots can be needed (%d players + %d survivors + %d infected/spare). Raise +sv_setmax (max 31) or lower l4d2mp_survivor_limit.",
			MaxClients, required, MP_Config_GetInt("l4d2mp_max_players"), MP_Config_GetInt("l4d2mp_survivor_limit"), TOOLZ_INFECTED_RESERVE);
	}
}

// sm_l4d2mp_status lines:
//   l4d2mp toolz ok sv_maxplayers=8 wanted=8
//   l4d2mp slots maxclients=31 required=24 ok
void Toolz_PrintStatus(int client)
{
	ConVar cvar = FindConVar("sv_maxplayers");
	if (cvar != null)
	{
		ReplyToCommand(client, "l4d2mp toolz %s sv_maxplayers=%d wanted=%d",
			cvar.IntValue == g_Toolz_MaxPlayers ? "ok" : "mismatch", cvar.IntValue, g_Toolz_MaxPlayers);
	}
	else
	{
		ReplyToCommand(client, "l4d2mp toolz ok sv_maxplayers=? wanted=%d", g_Toolz_MaxPlayers);
	}

	int required = Toolz_RequiredSlots();
	ReplyToCommand(client, "l4d2mp slots maxclients=%d required=%d %s", MaxClients, required, MaxClients >= required ? "ok" : "low");
}
