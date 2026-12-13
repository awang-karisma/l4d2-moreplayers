/*
 * Module afk_deadbot: when an idle player's survivor bot dies, the player takes it
 * over instead of becoming a full spectator.
 *
 * Upstream: [L4D2] 4+ Survivor Afk dead bot Fix (l4dafkfix_deadbot) 1.0h
 *           by MI 5, HarryPotter
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4dafkfix_deadbot
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Changes from upstream:
 *   - L4D1 support and the engine check removed (core handles it).
 *   - Functions prefixed AfkDeadbot_; logic unchanged.
 */

#define AFKDEADBOT_TEAM_SURVIVORS 2
#define AFKDEADBOT_TEAM_SPECTATOR 1

bool AfkDeadbot_Setup(GameData gd, char[] error, int maxlen)
{
	#pragma unused gd
	#pragma unused error
	#pragma unused maxlen
	return true;
}

bool AfkDeadbot_Enable(char[] error, int maxlen)
{
	#pragma unused error
	#pragma unused maxlen
	HookEvent("player_death", AfkDeadbot_Event_PlayerDeath, EventHookMode_Pre);
	return true;
}

static void AfkDeadbot_Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int bot = GetClientOfUserId(event.GetInt("userid"));

	if (bot && IsClientInGame(bot) && IsFakeClient(bot) && GetClientTeam(bot) == AFKDEADBOT_TEAM_SURVIVORS)
	{
		int idleplayer = AfkDeadbot_FindidOfIdlePlayer(bot);
		if (idleplayer != 0)
		{
			L4D_SetHumanSpec(bot, idleplayer);
			L4D_TakeOverBot(idleplayer);
		}
	}
}

static int AfkDeadbot_FindidOfIdlePlayer(int bot)
{
	if (HasEntProp(bot, Prop_Send, "m_humanSpectatorUserID"))
	{
		int client = GetClientOfUserId(GetEntProp(bot, Prop_Send, "m_humanSpectatorUserID"));
		if (client && IsClientInGame(client) && !IsFakeClient(client) && GetClientTeam(client) == AFKDEADBOT_TEAM_SPECTATOR)
		{
			return client;
		}
	}

	return 0;
}
