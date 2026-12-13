/*
 * slots/cleanup.sp: removal of surplus survivor bots and survivor counting helpers
 * (port of l4dmultislots 7.4, see slots.sp for the header and the list of changes).
 *
 * A survivor bot is surplus when nobody is idle on it (or it's dead) and there are
 * more than l4d2mp_min_survivors survivors. Kicks wait 15 s while survivors are in
 * the starting saferoom and 5 s afterwards, as upstream. Its items are dropped on the
 * floor (l4d2mp_bot_items_drop 1) or deleted (0).
 */

void Slots_ScheduleKick(int botUserId)
{
	CreateTimer(g_Slots_bLeftSafeRoom ? SLOTS_DELAY_KICK_NONEEDBOT : SLOTS_DELAY_KICK_NONEEDBOT_SAFE, Slots_Timer_KickNoNeededBot, botUserId);
}

void Slots_Event_BotReplacedPlayer(Event event, const char[] name, bool dontBroadcast)
{
	int fakebotid = event.GetInt("bot");
	int fakebot = GetClientOfUserId(fakebotid);
	if (fakebot && IsClientInGame(fakebot) && GetClientTeam(fakebot) == SLOTS_TEAM_SURVIVORS && IsFakeClient(fakebot))
	{
		Slots_ScheduleKick(fakebotid);
	}
}

// Fires for both directions of a bot/player swap, but not when an idle player takes
// over after their bot died (only player_spawn and player_team fire then).
void Slots_Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (client && IsClientInGame(client) && GetClientTeam(client) == SLOTS_TEAM_SURVIVORS && IsPlayerAlive(client))
	{
		if (IsFakeClient(client))
		{
			if (g_Slots_bEnableKick)
			{
				g_Slots_bEnableKick = false;
				Slots_ScheduleKick(userid);
			}
		}
		else if (g_Slots_bPluginHasStarted)
		{
			CreateTimer(0.2, Slots_Timer_KickNoNeededBot2);
		}
	}

	if (g_Slots_iPlayerSpawn == 0 && g_Slots_iRoundStart == 1)
	{
		CreateTimer(2.0, Slots_Timer_PluginStart);
	}
	g_Slots_iPlayerSpawn = 1;
}

void Slots_Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (client && IsClientInGame(client) && GetClientTeam(client) == SLOTS_TEAM_SURVIVORS && IsFakeClient(client))
	{
		Slots_ScheduleKick(userid);
	}
}

static Action Slots_Timer_KickNoNeededBot(Handle timer, int botid)
{
	if (Slots_TotalSurvivors() <= g_Slots_iMinSurvivors)
	{
		return Plugin_Continue;
	}

	int botclient = GetClientOfUserId(botid);
	if (botclient && IsClientInGame(botclient) && IsFakeClient(botclient) && GetClientTeam(botclient) == SLOTS_TEAM_SURVIVORS
		&& !IsClientInKickQueue(botclient)
		&& (!IsPlayerAlive(botclient) || !Slots_HasIdlePlayer(botclient)))
	{
		Slots_RemoveBot(botclient);
	}
	return Plugin_Continue;
}

static Action Slots_Timer_KickNoNeededBot2(Handle timer)
{
	if (Slots_TotalSurvivors() <= g_Slots_iMinSurvivors)
	{
		return Plugin_Continue;
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsFakeClient(i) && GetClientTeam(i) == SLOTS_TEAM_SURVIVORS
			&& !Slots_HasIdlePlayer(i) && !IsClientInKickQueue(i))
		{
			Slots_RemoveBot(i);
			return Plugin_Continue;
		}
	}

	return Plugin_Continue;
}

static void Slots_RemoveBot(int bot)
{
	if (g_Slots_bItemsDrop)
	{
		Slots_DropWeapons(bot);
	}
	else
	{
		Slots_StripWeapons(bot);
	}
	KickClient(bot, "Kicking surplus survivor bot");
}

void Slots_StripWeapons(int client)
{
	for (int slot = 0; slot <= 4; slot++)
	{
		int item = GetPlayerWeaponSlot(client, slot);
		if (item != -1)
		{
			RemovePlayerItem(client, item);
			RemoveEntity(item);
		}
	}
}

static void Slots_DropWeapons(int client)
{
	if (!IsPlayerAlive(client))
	{
		return; // a dead bot's items already lie where it died
	}

	for (int slot = 0; slot <= 4; slot++)
	{
		int item = GetPlayerWeaponSlot(client, slot);
		if (item != -1)
		{
			SDKHooks_DropWeapon(client, item);
		}
	}
}

// Survivors, humans and bots, not counting bots about to be kicked.
int Slots_TotalSurvivors()
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && GetClientTeam(i) == SLOTS_TEAM_SURVIVORS && !IsClientInKickQueue(i))
		{
			count++;
		}
	}
	return count;
}

// Alive survivor bots nobody is idle on.
int Slots_TotalAliveFreeBots()
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsFakeClient(i) && GetClientTeam(i) == SLOTS_TEAM_SURVIVORS && IsPlayerAlive(i) && !Slots_HasIdlePlayer(i))
		{
			count++;
		}
	}
	return count;
}

int Slots_TotalAliveSurvivors()
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && GetClientTeam(i) == SLOTS_TEAM_SURVIVORS && IsPlayerAlive(i))
		{
			count++;
		}
	}
	return count;
}

// Despite the name, upstream counts spectator-team humans (and spectator-team bots
// with an idle player). Kept as upstream wrote it so its fixes still diff cleanly.
int Slots_NumbersOfPlayersInSurvivorTeam()
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && GetClientTeam(i) == SLOTS_TEAM_SPECTATORS)
		{
			if (!IsFakeClient(i) || Slots_HasIdlePlayer(i))
			{
				count++;
			}
		}
	}
	return count;
}

int Slots_GetRandomAliveSurvivor()
{
	int count = 0;
	int clients[MAXPLAYERS + 1];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && GetClientTeam(i) == SLOTS_TEAM_SURVIVORS && IsPlayerAlive(i))
		{
			clients[count++] = i;
		}
	}
	return count == 0 ? 0 : clients[GetRandomInt(0, count - 1)];
}
