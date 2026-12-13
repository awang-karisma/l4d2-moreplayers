/*
 * slots/join.sp: getting players onto the survivor team (port of l4dmultislots 7.4,
 * see slots.sp for the header and the list of changes).
 *
 * A joining player takes over a free alive bot if there is one; otherwise, below
 * l4d2mp_survivor_limit, a new bot is spawned next to a random alive survivor, given
 * health and the loadout, and the player is attached to it (idle, so they click to
 * take control, as in upstream co-op). At the limit they can still take over a dead
 * bot; otherwise they spectate with a "survivor team is full" message.
 */

Action Slots_Command_AddBot(int client, int args)
{
	if (GetClientCount(false) >= MaxClients)
	{
		ReplyToCommand(client, "%T", "Slots_NoServerSlots", client);
		return Plugin_Handled;
	}

	int count = args > 0 ? GetCmdArgInt(1) : 1;
	int slotsLeft = MaxClients - GetClientCount(false);
	int userid = client > 0 ? GetClientUserId(client) : 0;
	for (int i = 1; i <= count && i <= slotsLeft; i++)
	{
		CreateTimer(0.1 * i, Slots_Timer_AddBot, userid, TIMER_FLAG_NO_MAPCHANGE);
	}
	return Plugin_Handled;
}

static Action Slots_Timer_AddBot(Handle timer, int userid)
{
	bool added = Slots_SpawnFakeClient(true, 0) > 0;

	// userid 0 = server console (RCON): report there.
	int client = userid > 0 ? GetClientOfUserId(userid) : 0;
	if (userid > 0 && (client == 0 || !IsClientInGame(client)))
	{
		return Plugin_Continue;
	}

	if (client > 0)
	{
		MP_PrintToChat(client, "%T", added ? "Slots_BotAdded" : "Slots_CannotSpawn", client);
	}
	else
	{
		PrintToServer("%T", added ? "Slots_BotAdded" : "Slots_CannotSpawn", LANG_SERVER);
	}
	return Plugin_Continue;
}

Action Slots_Command_Join(int client, int args)
{
	if (client == 0)
	{
		ReplyToCommand(client, "%T", "Slots_NotFromConsole", LANG_SERVER);
		return Plugin_Handled;
	}

	if (IsFakeClient(client) || !IsClientInGame(client))
	{
		return Plugin_Continue;
	}

	if (!g_Slots_bJoinCommand)
	{
		return Plugin_Handled;
	}

	if (!g_Slots_bSteamAuthorized[client])
	{
		MP_PrintToChat(client, "%T", "Slots_SteamNotAuthorized", client);
		return Plugin_Handled;
	}

	if (L4D_HasPlayerControlledZombies())
	{
		MP_PrintToChat(client, "%T", "Slots_CoopOnly", client);
		return Plugin_Handled;
	}

	CreateTimer(0.15, Slots_JoinTeam_ColdDown, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
	return Plugin_Handled;
}

Action Slots_JoinTeam_ColdDown(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (!client || !IsClientInGame(client))
	{
		return Plugin_Continue;
	}

	int team = GetClientTeam(client);
	if (team == SLOTS_TEAM_INFECTED)
	{
		ChangeClientTeam(client, SLOTS_TEAM_SPECTATORS);
		CreateTimer(0.5, Slots_Timer_AutoJoinTeam, GetClientUserId(client));
	}
	else if (team == SLOTS_TEAM_SURVIVORS)
	{
		if (!IsPlayerAlive(client))
		{
			PrintHintText(client, "%T", "Slots_WaitRescue", client, client);
		}
	}
	else if (Slots_IsClientIdle(client))
	{
		PrintHintText(client, "%T", "Slots_IdlePressMouse", client);
	}
	else if (Slots_TotalAliveFreeBots() == 0)
	{
		if (Slots_NumbersOfPlayersInSurvivorTeam() < 4)
		{
			int bot = Slots_FindBotToTakeOver(false);
			if (bot > 0) // e.g. 2 players + 2 dead bots: the new player takes over a dead bot
			{
				L4D_SetHumanSpec(bot, client);
				L4D_TakeOverBot(client);
				return Plugin_Continue;
			}
		}

		if (Slots_TotalSurvivors() >= g_Slots_iMaxSurvivors)
		{
			int bot = Slots_FindBotToTakeOver(false);
			if (bot > 0)
			{
				L4D_SetHumanSpec(bot, client);
				L4D_TakeOverBot(client);
			}
			else
			{
				PrintHintText(client, "%T", "Slots_NoSurvivorSlots", client);
				g_Slots_bMaxLimitReached[client] = true;
			}
			return Plugin_Continue;
		}

		if (Slots_SpawnFakeClient(false, client) <= 0)
		{
			PrintHintText(client, "%T", "Slots_CannotSpawn", client);
		}
	}
	else
	{
		Slots_TakeOverBotIfAny(client);
	}

	return Plugin_Continue;
}

static Action Slots_Timer_AutoJoinTeam(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (!client || !IsClientInGame(client))
	{
		return Plugin_Continue;
	}

	if (GetClientTeam(client) == SLOTS_TEAM_SURVIVORS || Slots_IsClientIdle(client))
	{
		return Plugin_Continue;
	}

	CreateTimer(0.1, Slots_JoinTeam_ColdDown, userid, TIMER_FLAG_NO_MAPCHANGE);
	return Plugin_Continue;
}

Action Slots_Timer_NewPlayerAutoJoinTeam_Coop(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (!client || !IsClientInGame(client))
	{
		return Plugin_Stop;
	}

	if (g_Slots_bMaxLimitReached[client])
	{
		return Plugin_Stop;
	}

	int team = GetClientTeam(client);
	if (team == SLOTS_TEAM_SURVIVORS || team == SLOTS_TEAM_INFECTED || Slots_IsClientIdle(client))
	{
		return Plugin_Stop;
	}

	CreateTimer(0.1, Slots_JoinTeam_ColdDown, userid, TIMER_FLAG_NO_MAPCHANGE);
	return Plugin_Continue;
}

static void Slots_TakeOverBotIfAny(int client)
{
	if (!IsClientInGame(client) || GetClientTeam(client) == SLOTS_TEAM_SURVIVORS || IsFakeClient(client))
	{
		return;
	}

	int fakebot = Slots_FindBotToTakeOver(true);
	if (fakebot == 0)
	{
		PrintHintText(client, "%T", "Slots_NoBots", client);
		return;
	}

	if (IsPlayerAlive(fakebot))
	{
		L4D_SetHumanSpec(fakebot, client);
		SetEntProp(client, Prop_Send, "m_iObserverMode", 5);
		if (L4D_HasPlayerControlledZombies())
		{
			L4D_TakeOverBot(client);
		}
	}
}

int Slots_FindBotToTakeOver(bool alive)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsFakeClient(i) && GetClientTeam(i) == SLOTS_TEAM_SURVIVORS
			&& !Slots_HasIdlePlayer(i) && IsPlayerAlive(i) == alive)
		{
			return i;
		}
	}
	return 0;
}

// Spawns a survivor bot next to a random alive survivor. With player_client, the
// player is attached to it on the next frame. Returns the bot's userid, or 0.
int Slots_SpawnFakeClient(bool bAdmBot, int player_client)
{
	int iAliveSurvivor = Slots_GetRandomAliveSurvivor();
	if (iAliveSurvivor == 0 || GetClientCount(false) >= MaxClients)
	{
		return 0;
	}

	int fakeclient = MP_CreateSurvivorBot();
	if (fakeclient > 0 && IsClientInGame(fakeclient))
	{
		int fakeuserid = GetClientUserId(fakeclient);
		float teleportOrigin[3];
		GetClientAbsOrigin(iAliveSurvivor, teleportOrigin);

		DataPack hPack = new DataPack();
		hPack.WriteCell(fakeuserid);
		hPack.WriteFloatArray(teleportOrigin, 3);
		hPack.WriteCell(player_client > 0 ? GetClientUserId(player_client) : 0);

		RequestFrame(Slots_OnNextFrame, hPack);
		g_Slots_bEnableKick = !bAdmBot;
		return fakeuserid;
	}

	return 0;
}

static void Slots_OnNextFrame(DataPack hPack)
{
	float nPos[3];
	hPack.Reset();
	int bot = GetClientOfUserId(hPack.ReadCell());
	hPack.ReadFloatArray(nPos, 3);
	int player_client = GetClientOfUserId(hPack.ReadCell());
	delete hPack;

	if (!bot || !IsClientInGame(bot))
	{
		return;
	}

	TeleportEntity(bot, nPos, NULL_VECTOR, NULL_VECTOR);

	if (player_client && !IsClientInGame(player_client))
	{
		player_client = 0;
	}

	Slots_SetHealth(bot);
	Slots_GiveItems(bot);

	if (g_Slots_bExtraKits && g_Slots_bPluginHasStarted && !g_Slots_bLeftSafeRoom)
	{
		Slots_SpawnFirstAidKit(nPos);
	}

	if (g_Slots_bLeftSafeRoom && g_Slots_fInvincibleTime > 0.0)
	{
		g_Slots_fSpawnGodTime[bot] = GetEngineTime() + g_Slots_fInvincibleTime;
		SDKUnhook(bot, SDKHook_OnTakeDamage, Slots_OnTakeDamage);
		SDKHook(bot, SDKHook_OnTakeDamage, Slots_OnTakeDamage);
	}

	if (player_client > 0)
	{
		ChangeClientTeam(player_client, SLOTS_TEAM_SPECTATORS);
		L4D_SetHumanSpec(bot, player_client);
		SetEntProp(player_client, Prop_Send, "m_iObserverMode", 5);
		if (L4D_HasPlayerControlledZombies())
		{
			L4D_TakeOverBot(player_client);
		}
	}
}

static void Slots_SetHealth(int client)
{
	float buffer = GetEntDataFloat(client, g_Slots_iBufferHP);
	SetEntProp(client, Prop_Send, "m_iHealth", g_Slots_iRespawnHP, 1);
	SetEntDataFloat(client, g_Slots_iBufferHP, buffer + float(g_Slots_iRespawnBuffHP), true);
}

// l4d2mp_spawn_loadout replaces upstream's numeric weapon tables. Empty = keep what
// the bot spawned with. A survivor always ends up with a secondary weapon.
static void Slots_GiveItems(int bot)
{
	if (g_Slots_iLoadoutCount == 0)
	{
		return;
	}

	Slots_StripWeapons(bot);

	for (int i = 0; i < g_Slots_iLoadoutCount; i++)
	{
		if (GivePlayerItem(bot, g_Slots_sLoadout[i]) == -1)
		{
			MP_LogOncePerMap("slots", g_Slots_sLoadout[i], "l4d2mp_spawn_loadout: can't give \"%s\" (unknown item name?); skipped", g_Slots_sLoadout[i]);
		}
	}

	if (GetPlayerWeaponSlot(bot, 1) == -1)
	{
		GivePlayerItem(bot, "weapon_pistol");
	}
}

void Slots_SpawnFirstAidKit(const float vPos[3])
{
	int weapon = CreateEntityByName("weapon_first_aid_kit");
	if (weapon <= MaxClients || !IsValidEntity(weapon))
	{
		return;
	}
	if (weapon > SLOTS_ENTITY_SAFE_LIMIT)
	{
		RemoveEntity(weapon);
		return;
	}

	DispatchSpawn(weapon);
	TeleportEntity(weapon, vPos, NULL_VECTOR, NULL_VECTOR);
}

void Slots_Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	int oldteam = event.GetInt("oldteam");

	// An idle player leaving their bot (changing team or disconnecting): the bot is surplus.
	if (oldteam == SLOTS_TEAM_SPECTATORS || event.GetBool("disconnect"))
	{
		if (client && IsClientInGame(client) && !IsFakeClient(client) && GetClientTeam(client) == SLOTS_TEAM_SPECTATORS)
		{
			for (int i = 1; i <= MaxClients; i++)
			{
				if (IsClientInGame(i) && IsFakeClient(i) && GetClientTeam(i) == SLOTS_TEAM_SURVIVORS && IsPlayerAlive(i)
					&& HasEntProp(i, Prop_Send, "m_humanSpectatorUserID")
					&& GetClientOfUserId(GetEntProp(i, Prop_Send, "m_humanSpectatorUserID")) == client)
				{
					Slots_ScheduleKick(GetClientUserId(i));
					break;
				}
			}
		}
	}
}

void Slots_Event_PlayerDisconnect(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!client || !IsClientInGame(client) || IsFakeClient(client))
	{
		return;
	}

	char steamid[32];
	if (GetClientAuthId(client, AuthId_SteamID64, steamid, sizeof(steamid), true))
	{
		g_Slots_smSteamIDToObserver.Remove(steamid);
	}
}

// Remember who is spectating (not idle) when the map changes, so they aren't
// auto-joined on the next map.
void Slots_SaveObservers()
{
	char steamid[32];
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsClientInGame(client) && !IsFakeClient(client)
			&& GetClientTeam(client) == SLOTS_TEAM_SPECTATORS && !Slots_IsClientIdle(client)
			&& GetClientAuthId(client, AuthId_SteamID64, steamid, sizeof(steamid), true))
		{
			g_Slots_smSteamIDToObserver.SetValue(steamid, true, true);
		}
	}
}

// changelevel from the console, a vote, an admin menu or a plugin: players' teams
// are still readable at this point (idle players too).
Action Slots_ServerCmd_changelevel(int client, const char[] command, int argc)
{
	if (client == 0)
	{
		Slots_SaveObservers();
	}
	return Plugin_Continue;
}

bool Slots_HasIdlePlayer(int bot)
{
	return HasEntProp(bot, Prop_Send, "m_humanSpectatorUserID") && GetEntProp(bot, Prop_Send, "m_humanSpectatorUserID") > 0;
}

bool Slots_IsClientIdle(int client)
{
	if (GetClientTeam(client) != SLOTS_TEAM_SPECTATORS)
	{
		return false;
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsFakeClient(i) && GetClientTeam(i) == SLOTS_TEAM_SURVIVORS && IsPlayerAlive(i)
			&& HasEntProp(i, Prop_Send, "m_humanSpectatorUserID")
			&& GetClientOfUserId(GetEntProp(i, Prop_Send, "m_humanSpectatorUserID")) == client)
		{
			return true;
		}
	}
	return false;
}
