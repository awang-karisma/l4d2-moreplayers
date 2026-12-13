/*
 * slots/roundstart.sp: round flow (port of l4dmultislots 7.4, see slots.sp for the
 * header and the list of changes): round start/end, survivors present at round
 * start, extra first-aid kits, spawn invincibility, finale and map transitions.
 */

void Slots_Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_Slots_bFinalHasStarted = false;
	g_Slots_bEnableKick = false;
	g_Slots_bLeftSafeRoom = false;
	g_Slots_bPluginHasStarted = false;
	for (int client = 1; client <= MaxClients; client++)
	{
		g_Slots_fSpawnGodTime[client] = 0.0;
		if (IsClientInGame(client))
		{
			SDKUnhook(client, SDKHook_OnTakeDamage, Slots_OnTakeDamage);
		}
	}

	// Start once both round_start and the first player_spawn have happened.
	if (g_Slots_iPlayerSpawn == 1 && g_Slots_iRoundStart == 0)
	{
		CreateTimer(2.0, Slots_Timer_PluginStart);
	}
	g_Slots_iRoundStart = 1;
}

void Slots_Event_RoundEnd(Event event, const char[] name, bool dontBroadcast)
{
	g_Slots_bEnableKick = false;
	Slots_ClearDefault();
	Slots_ResetTimer();
}

void Slots_Event_SurvivalRoundStart(Event event, const char[] name, bool dontBroadcast)
{
	if (g_Slots_bLeftSafeRoom || L4D_GetGameModeType() != GAMEMODE_SURVIVAL)
	{
		return;
	}
	Slots_GameStart();
}

void Slots_Event_FinaleStart(Event event, const char[] name, bool dontBroadcast)
{
	if (g_Slots_bFinalHasStarted)
	{
		return;
	}

	if (g_Slots_bExtraKits)
	{
		int client = Slots_GetRandomAliveSurvivor();
		int amount = Slots_TotalSurvivors() - 4; // everyone, alive or not
		if (amount > 0 && client > 0)
		{
			float vPos[3];
			GetClientAbsOrigin(client, vPos);
			for (int i = 1; i <= amount; i++)
			{
				Slots_SpawnFirstAidKit(vPos);
			}
		}
	}

	g_Slots_bFinalHasStarted = true;
}

void Slots_Event_MapTransition(Event event, const char[] name, bool dontBroadcast)
{
	g_Slots_iSurvivorTransition = 0;
	// Wait for idle players to take their bots back before counting.
	CreateTimer(1.5, Slots_Timer_Event_MapTransition, _, TIMER_FLAG_NO_MAPCHANGE);
}

static Action Slots_Timer_Event_MapTransition(Handle timer)
{
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsClientInGame(client) && !IsFakeClient(client) && GetClientTeam(client) == SLOTS_TEAM_SURVIVORS)
		{
			g_Slots_iSurvivorTransition++;
		}
	}

	Slots_SaveObservers();
	return Plugin_Continue;
}

void Slots_Event_FinaleWin(Event event, const char[] name, bool dontBroadcast)
{
	Slots_SaveObservers();
}

void Slots_Event_SurvivorRescued(Event event, const char[] name, bool dontBroadcast)
{
	CreateTimer(0.1, Slots_Timer_GiveRandomT1Weapon, event.GetInt("victim"), TIMER_FLAG_NO_MAPCHANGE);
}

// Invincibility moves with the survivor when a bot and a player swap.
void Slots_OnBotSwap(Event event, const char[] name, bool dontBroadcast)
{
	int bot = GetClientOfUserId(event.GetInt("bot"));
	int player = GetClientOfUserId(event.GetInt("player"));
	if (bot <= 0 || player <= 0)
	{
		return;
	}

	int from = player, to = bot;
	if (strcmp(name, "player_bot_replace") != 0)
	{
		from = bot;
		to = player;
	}

	g_Slots_fSpawnGodTime[to] = g_Slots_fSpawnGodTime[from];
	g_Slots_fSpawnGodTime[from] = 0.0;
	SDKUnhook(to, SDKHook_OnTakeDamage, Slots_OnTakeDamage);
	SDKHook(to, SDKHook_OnTakeDamage, Slots_OnTakeDamage);
}

// Started by whichever of round_start and the first player_spawn comes second.
Action Slots_Timer_PluginStart(Handle timer)
{
	Slots_ClearDefault();

	// Fill up to l4d2mp_min_survivors (hard-coded spawn_survivors_roundstart 1).
	CreateTimer(0.2, Slots_Timer_SpawnSurvivorWhenRoundStarts, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);

	delete g_Slots_hSpecCheckTimer;
	g_Slots_hSpecCheckTimer = CreateTimer(SLOTS_SPEC_MESSAGE_INTERVAL, Slots_Timer_SpecCheck, _, TIMER_REPEAT);

	if (L4D_GetGameModeType() != GAMEMODE_SURVIVAL)
	{
		delete g_Slots_hPlayerLeftStartTimer;
		g_Slots_hPlayerLeftStartTimer = CreateTimer(1.0, Slots_Timer_PlayerLeftStart, _, TIMER_REPEAT);
	}

	// One extra kit per survivor beyond four. After a campaign transition, count the
	// humans who arrived (bots are restored later).
	int amount;
	if ((L4D_IsCoopMode() || L4D2_IsRealismMode()) && g_Slots_iSurvivorTransition > 0)
	{
		amount = g_Slots_iSurvivorTransition - 4;
	}
	else
	{
		amount = Slots_TotalSurvivors() - 4;
	}
	g_Slots_iSurvivorTransition = 0;

	int client = Slots_GetRandomAliveSurvivor();
	if (g_Slots_bExtraKits && amount > 0 && client > 0)
	{
		float vPos[3];
		GetClientAbsOrigin(client, vPos);
		for (int i = 1; i <= amount; i++)
		{
			Slots_SpawnFirstAidKit(vPos);
		}
	}
	g_Slots_bPluginHasStarted = true;

	return Plugin_Continue;
}

static Action Slots_Timer_SpawnSurvivorWhenRoundStarts(Handle timer)
{
	int team_count = Slots_TotalAliveSurvivors();
	if (team_count < 4)
	{
		return Plugin_Continue; // the game hasn't spawned its own survivors yet
	}

	if (team_count < g_Slots_iMinSurvivors)
	{
		Slots_SpawnFakeClient(false, 0);
		return Plugin_Continue;
	}

	return Plugin_Stop;
}

static Action Slots_Timer_SpecCheck(Handle timer)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
		{
			continue;
		}

		int team = GetClientTeam(i);
		if (team == SLOTS_TEAM_SPECTATORS && g_Slots_bJoinCommand && !Slots_IsClientIdle(i))
		{
			MP_PrintToChat(i, "%T", "Slots_TypeJoin", i, i);
		}
		else if (team == SLOTS_TEAM_SURVIVORS && !IsPlayerAlive(i))
		{
			MP_PrintToChat(i, "%T", "Slots_WaitRescue", i, i);
		}
	}

	return Plugin_Continue;
}

static Action Slots_Timer_PlayerLeftStart(Handle timer)
{
	if (L4D_HasAnySurvivorLeftSafeArea())
	{
		Slots_GameStart();
		g_Slots_hPlayerLeftStartTimer = null;
		return Plugin_Stop;
	}
	return Plugin_Continue;
}

static void Slots_GameStart()
{
	g_Slots_bLeftSafeRoom = true;
}

void Slots_ClearDefault()
{
	g_Slots_iRoundStart = 0;
	g_Slots_iPlayerSpawn = 0;
}

void Slots_ResetTimer()
{
	delete g_Slots_hSpecCheckTimer;
	delete g_Slots_hPlayerLeftStartTimer;
}

// Spawn protection after survivors left the saferoom: no damage from players on a
// team or from common infected and witches, until the time runs out.
Action Slots_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damageType)
{
	if (!IsValidEntity(inflictor) || damage <= 0.0)
	{
		return Plugin_Continue;
	}

	if (g_Slots_fSpawnGodTime[victim] < GetEngineTime())
	{
		SDKUnhook(victim, SDKHook_OnTakeDamage, Slots_OnTakeDamage);
		return Plugin_Continue;
	}

	if (GetClientTeam(victim) == SLOTS_TEAM_SURVIVORS)
	{
		if (attacker > 0 && attacker <= MaxClients && IsClientInGame(attacker) && GetClientTeam(attacker) != SLOTS_TEAM_SPECTATORS)
		{
			return Plugin_Handled;
		}

		char sClassname[64];
		GetEntityClassname(inflictor, sClassname, sizeof(sClassname));
		if (strcmp(sClassname, "infected") == 0 || strcmp(sClassname, "witch") == 0)
		{
			return Plugin_Handled;
		}
	}

	return Plugin_Continue;
}

// A survivor rescued from a closet has only a pistol: give a random tier-1 weapon
// unless survivor_respawn_with_guns is 0.
static Action Slots_Timer_GiveRandomT1Weapon(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (!client || !IsClientInGame(client) || GetClientTeam(client) != SLOTS_TEAM_SURVIVORS || !IsPlayerAlive(client))
	{
		return Plugin_Continue;
	}

	if (GetPlayerWeaponSlot(client, 0) != -1 || g_Slots_survivor_respawn_with_guns.IntValue <= 0)
	{
		return Plugin_Continue;
	}

	switch (GetRandomInt(1, 4))
	{
		case 1: GivePlayerItem(client, "weapon_smg");
		case 2: GivePlayerItem(client, "weapon_pumpshotgun");
		case 3: GivePlayerItem(client, "weapon_smg_silenced");
		case 4: GivePlayerItem(client, "weapon_shotgun_chrome");
	}
	return Plugin_Continue;
}
