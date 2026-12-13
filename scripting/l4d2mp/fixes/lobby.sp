/*
 * Module lobby: a lobby-reserved server only admits the lobby's party (4 in co-op),
 * so players 5+ can't join. Remove the reservation once the lobby is full.
 *
 * Upstream: L4D1/2 Remove Lobby Reservation (l4d_unreservelobby) 1.7h by Downtown1, Harry
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_unreservelobby
 *           (original https://forums.alliedmods.net/showthread.php?t=94415)
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * l4d2mp_lobby:
 *   0  leave lobby reservation alone (the module does nothing);
 *   1  upstream behavior: remove the reservation once the lobby is full, restore
 *      sv_allow_lobby_connect_only when the server empties, and send heartbeats while
 *      reserved with free slots;
 *   2  never reserve: L4DToolZ sv_force_unreserved 1.
 *
 * Changes from upstream:
 *   - Cvars dropped: _full is l4d2mp_lobby 1; _trigger hard-coded to the upstream
 *     default 0 (4 in co-op, 8 with player-controlled infected); _heartbeat_interval
 *     hard-coded to the upstream default 30 s.
 *   - The sm_unreserve admin command is not ported (not in the plan's command set;
 *     mode 2 covers servers that never want a reservation).
 *   - sv_allow_lobby_connect_only is changed through MP_GameCvar_Set, so the value
 *     from before the plugin is restored when it unloads.
 *   - L4D1 removed; functions and globals prefixed Lobby_.
 */

#define LOBBY_MAXHUMANS_VERSUS 8
#define LOBBY_MAXHUMANS_OTHER  4
#define LOBBY_HEARTBEAT_INTERVAL 30.0

static int g_Lobby_iMode;
static ConVar g_Lobby_sv_allow_lobby_connect_only;
static int g_Lobby_iAllowLobbyDefault;
static bool g_Lobby_bFirstMap = true;
static bool g_Lobby_bIsServerUnreserved;
static Handle g_Lobby_hColdDownTimer;
static Handle g_Lobby_hHeartbeatTimer;

bool Lobby_Setup(GameData gd, char[] error, int maxlen)
{
	#pragma unused gd
	g_Lobby_sv_allow_lobby_connect_only = FindConVar("sv_allow_lobby_connect_only");
	if (g_Lobby_sv_allow_lobby_connect_only == null)
	{
		strcopy(error, maxlen, "cvar sv_allow_lobby_connect_only not found");
		return false;
	}
	return true;
}

bool Lobby_Enable(char[] error, int maxlen)
{
	g_Lobby_iMode = MP_Config_GetInt("l4d2mp_lobby");

	switch (g_Lobby_iMode)
	{
		case 1:
		{
			// Enable runs from the first OnConfigsExecuted, which is where upstream
			// captured the default.
			g_Lobby_iAllowLobbyDefault = g_Lobby_sv_allow_lobby_connect_only.IntValue;
			g_Lobby_sv_allow_lobby_connect_only.AddChangeHook(Lobby_ConVarChanged_AllowLobby);
			HookEvent("player_disconnect", Lobby_Event_PlayerDisconnect);
			Lobby_OnConfigsExecuted();
		}
		case 2:
		{
			if (FindConVar("sv_force_unreserved") != null)
			{
				if (!MP_GameCvar_SetInt("sv_force_unreserved", 1))
				{
					strcopy(error, maxlen, "could not set sv_force_unreserved 1");
					return false;
				}
			}
			else
			{
				// Registered as a command by this L4DToolZ build.
				ServerCommand("sv_force_unreserved 1");
			}
		}
	}
	return true;
}

static void Lobby_ConVarChanged_AllowLobby(ConVar hCvar, const char[] sOldVal, const char[] sNewVal)
{
	if (g_Lobby_bIsServerUnreserved)
	{
		if (!L4D_LobbyIsReserved())
		{
			// Unreserved: sv_allow_lobby_connect_only must stay 0.
			Lobby_SetAllowLobby(0);
		}
		else
		{
			g_Lobby_bIsServerUnreserved = false;
		}
	}
}

void Lobby_OnMapEnd()
{
	delete g_Lobby_hColdDownTimer;
	delete g_Lobby_hHeartbeatTimer;
}

void Lobby_OnConfigsExecuted()
{
	if (g_Lobby_iMode != 1)
	{
		return;
	}

	if (!g_Lobby_bFirstMap)
	{
		delete g_Lobby_hColdDownTimer;
		g_Lobby_hColdDownTimer = CreateTimer(10.0, Lobby_Timer_ColdDown);
	}
	g_Lobby_bFirstMap = false;

	delete g_Lobby_hHeartbeatTimer;
	g_Lobby_hHeartbeatTimer = CreateTimer(LOBBY_HEARTBEAT_INTERVAL, Lobby_Timer_Heartbeat);
}

void Lobby_OnClientConnected(int client)
{
	if (g_Lobby_iMode != 1 || IsFakeClient(client))
	{
		return;
	}

	if (L4D_LobbyIsReserved() && Lobby_IsServerLobbyFull())
	{
		MP_Log("lobby", "Lobby is full; removed the lobby reservation so more players can join");

		L4D_LobbyUnreserve();
		Lobby_SetAllowLobby(0);
		g_Lobby_bIsServerUnreserved = true;
	}
}

static void Lobby_Event_PlayerDisconnect(Event event, const char[] name, bool dontBroadcast)
{
	// event.GetBool("bot") is always false in L4D2; bots have networkid "BOT".
	char networkid[32];
	event.GetString("networkid", networkid, sizeof(networkid));
	if (strcmp(networkid, "BOT", false) == 0)
	{
		return;
	}

	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if ((userid > 0 && client == 0) // left during a map change; check again in a few seconds
		|| (client && !IsFakeClient(client)))
	{
		delete g_Lobby_hColdDownTimer;
		g_Lobby_hColdDownTimer = CreateTimer(3.0, Lobby_Timer_ColdDown);
	}
}

static Action Lobby_Timer_ColdDown(Handle timer)
{
	g_Lobby_hColdDownTimer = null;

	if (Lobby_CheckIfPlayerInServer(0))
	{
		if (L4D_LobbyIsReserved() && !Lobby_IsServerLobbyFull())
		{
			ServerCommand("heartbeat");
		}
		return Plugin_Continue;
	}

	if (L4D_LobbyIsReserved())
	{
		MP_Log("lobby", "Server is empty; removed the lobby reservation");
		L4D_LobbyUnreserve();
	}

	g_Lobby_bIsServerUnreserved = false;
	Lobby_SetAllowLobby(g_Lobby_iAllowLobbyDefault);
	return Plugin_Continue;
}

static Action Lobby_Timer_Heartbeat(Handle timer)
{
	g_Lobby_hHeartbeatTimer = null;

	if (Lobby_CheckIfPlayerInServer(0))
	{
		// Tell the master server this reserved server still has free slots, so
		// matchmaking fills them sooner.
		if (L4D_LobbyIsReserved() && !Lobby_IsServerLobbyFull())
		{
			ServerCommand("heartbeat");
		}

		g_Lobby_hHeartbeatTimer = CreateTimer(LOBBY_HEARTBEAT_INTERVAL, Lobby_Timer_Heartbeat);
	}

	return Plugin_Continue;
}

static void Lobby_SetAllowLobby(int value)
{
	MP_GameCvar_SetInt("sv_allow_lobby_connect_only", value);
}

static bool Lobby_IsServerLobbyFull()
{
	int humans = Lobby_GetHumanCount();
	if (L4D_HasPlayerControlledZombies())
	{
		return humans >= LOBBY_MAXHUMANS_VERSUS;
	}
	return humans >= LOBBY_MAXHUMANS_OTHER;
}

static int Lobby_GetHumanCount()
{
	int humans = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientConnected(i) && !IsFakeClient(i))
		{
			if (IsClientInGame(i))
			{
				humans++;
			}
			else if (GetClientUserId(i) > 0)
			{
				// Still connecting, or a "ghost" left over from a disconnect during a map change.
				humans++;
			}
		}
	}
	return humans;
}

static bool Lobby_CheckIfPlayerInServer(int client)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientConnected(i) && !IsFakeClient(i) && i != client)
		{
			return true;
		}
	}
	return false;
}

// sm_l4d2mp_status line: "l4d2mp lobby mode=<0|1|2> reserved=<0|1>"
void Lobby_PrintStatus(int client)
{
	ReplyToCommand(client, "l4d2mp lobby mode=%d reserved=%d", g_Lobby_iMode, L4D_LobbyIsReserved() ? 1 : 0);
}
