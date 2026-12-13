/*
 * Module upgrade_pack: an ammo upgrade pack is marked used per survivor character
 * and can be used a fixed number of times, so with 5+ survivors (or duplicate
 * characters) some survivors can't take ammo. Track use per client instead, and
 * remove the pack once every survivor has used it.
 *
 * Upstream: Upgrade Pack Fixes (l4d_both_fixUpgradePack) 1.0h-2024/3/27
 *           by bullet28, V10, Silvers, Harry
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_both_fixUpgradePack
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Hard-coded upstream defaults (cvars not exposed):
 *   l4d_both_fixUpgradePack_denied_sound      1    deny sound when already used
 *   l4d_both_fixUpgradePack_clear_time        100  remove a pack 100 s after first use
 *   l4d_both_fixUpgradePack_incendiary_multi  1.0  \ no ammo multiplier, so the
 *   l4d_both_fixUpgradePack_explosive_multi   1.0  / PostThink multiply code isn't ported
 *
 * Other changes from upstream:
 *   - The check for l4d2_upgradepackfix.smx / l4d2_upgrade_block.smx is an
 *     "incompatible" conflict guard entry.
 *   - L4D1 branches removed; functions and globals prefixed UpgradePack_.
 */

#define UPGRADEPACK_DENY_SOUND  "buttons/button11.wav"
#define UPGRADEPACK_CLEAR_TIME  100.0
#define UPGRADEPACK_MAXENTITIES 2048

static int g_UpgradePack_iCanUseCount;
static ArrayList g_UpgradePack_aUsed[MAXPLAYERS + 1];
static float g_UpgradePack_fLastSoundTime[MAXPLAYERS + 1];
static Handle g_UpgradePack_hDeleteTimer[UPGRADEPACK_MAXENTITIES + 1];

bool UpgradePack_Setup(GameData gd, char[] error, int maxlen)
{
	return MP_GD_GetOffset(gd, "m_iUpgradePackCanUseCount", g_UpgradePack_iCanUseCount, error, maxlen);
}

bool UpgradePack_Enable(char[] error, int maxlen)
{
	#pragma unused error
	#pragma unused maxlen

	UpgradePack_ResetAll();
	HookEvent("round_start", UpgradePack_Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_bot_replace", UpgradePack_OnBotSwap);
	HookEvent("bot_player_replace", UpgradePack_OnBotSwap);
	UpgradePack_OnMapStart();
	return true;
}

void UpgradePack_OnMapStart()
{
	PrecacheSound(UPGRADEPACK_DENY_SOUND, true);
}

void UpgradePack_OnClientDisconnect(int client)
{
	UpgradePack_Reset(client);
}

static void UpgradePack_Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	UpgradePack_ResetAll();
}

// The used list moves with the survivor when a bot and a player swap.
static void UpgradePack_OnBotSwap(Event event, const char[] name, bool dontBroadcast)
{
	int bot = GetClientOfUserId(event.GetInt("bot"));
	int player = GetClientOfUserId(event.GetInt("player"));
	if (bot <= 0 || bot > MaxClients || player <= 0 || player > MaxClients
		|| g_UpgradePack_aUsed[player] == null || g_UpgradePack_aUsed[bot] == null)
	{
		return;
	}

	if (strcmp(name, "player_bot_replace") == 0)
	{
		delete g_UpgradePack_aUsed[bot];
		g_UpgradePack_aUsed[bot] = g_UpgradePack_aUsed[player];
		g_UpgradePack_aUsed[player] = new ArrayList();
	}
	else
	{
		delete g_UpgradePack_aUsed[player];
		g_UpgradePack_aUsed[player] = g_UpgradePack_aUsed[bot];
		g_UpgradePack_aUsed[bot] = new ArrayList();
	}
}

static void UpgradePack_ResetAll()
{
	for (int client = 1; client <= MaxClients; client++)
	{
		UpgradePack_Reset(client);
	}
}

static void UpgradePack_Reset(int client)
{
	delete g_UpgradePack_aUsed[client];
	g_UpgradePack_aUsed[client] = new ArrayList();
}

void UpgradePack_OnEntityCreated(int entity, const char[] classname)
{
	if (!UpgradePack_IsValidEntityIndex(entity) || classname[0] != 'u')
	{
		return;
	}

	if (strcmp(classname, "upgrade_ammo_explosive", false) == 0 || strcmp(classname, "upgrade_ammo_incendiary", false) == 0)
	{
		RequestFrame(UpgradePack_NextFrame, EntIndexToEntRef(entity));
	}
}

void UpgradePack_OnEntityDestroyed(int entity)
{
	if (UpgradePack_IsValidEntityIndex(entity))
	{
		delete g_UpgradePack_hDeleteTimer[entity];
	}
}

// Upstream has one callback per ammo type that only differ in remembering the
// type for the (not ported) multiplier.
static void UpgradePack_NextFrame(int entRef)
{
	int entity = EntRefToEntIndex(entRef);
	if (entity == INVALID_ENT_REFERENCE)
	{
		return;
	}

	SDKHook(entity, SDKHook_Use, UpgradePack_OnUse);

	// A new entity with a reused index: forget earlier uses of that index.
	int index;
	for (int i = 1; i <= MaxClients; i++)
	{
		if ((index = g_UpgradePack_aUsed[i].FindValue(entRef)) != -1)
		{
			g_UpgradePack_aUsed[i].Erase(index);
		}
	}
}

static Action UpgradePack_OnUse(int entity, int activator, int caller, UseType type, float value)
{
	// Never let the game's own use counter run out.
	SetEntData(entity, g_UpgradePack_iCanUseCount, 127, 1, true);

	int client = caller;
	if (!UpgradePack_IsSurvivor(client) || GetPlayerWeaponSlot(client, 0) == -1)
	{
		return Plugin_Continue;
	}

	if (!IsFakeClient(client)) // a bot would loop trying to take it
	{
		SetEntProp(entity, Prop_Send, "m_iUsedBySurvivorsMask", 0);
	}

	int entRef = EntIndexToEntRef(entity);
	if (g_UpgradePack_aUsed[client].FindValue(entRef) != -1)
	{
		UpgradePack_PlayDenySound(client);
		UpgradePack_CheckKillPackage(entity);
		return Plugin_Handled;
	}

	g_UpgradePack_aUsed[client].Push(entRef);
	g_UpgradePack_fLastSoundTime[client] = GetEngineTime();
	UpgradePack_SetUsedBySurvivor(client, entity);
	UpgradePack_CheckKillPackage(entity);
	return Plugin_Continue;
}

static void UpgradePack_SetUsedBySurvivor(int client, int entity)
{
	int usedMask = GetEntProp(entity, Prop_Send, "m_iUsedBySurvivorsMask");
	if (!(usedMask & (1 << client - 1)))
	{
		return; // as upstream: only keeps a bit that is already set
	}
	SetEntProp(entity, Prop_Send, "m_iUsedBySurvivorsMask", usedMask | (1 << client - 1));
}

static void UpgradePack_PlayDenySound(int client)
{
	float now = GetEngineTime();
	if (now > g_UpgradePack_fLastSoundTime[client] + 2.0)
	{
		if (!IsFakeClient(client))
		{
			EmitSoundToClient(client, UPGRADEPACK_DENY_SOUND, client, SNDCHAN_ITEM);
		}
		g_UpgradePack_fLastSoundTime[client] = now;
	}
}

// Remove the pack once every survivor has used it, or 100 s after first use.
static void UpgradePack_CheckKillPackage(int entity)
{
	int entRef = EntIndexToEntRef(entity);
	bool allUsed = true;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (UpgradePack_IsSurvivor(i) && g_UpgradePack_aUsed[i].FindValue(entRef) == -1)
		{
			allUsed = false;
			break;
		}
	}

	if (allUsed)
	{
		int index;
		for (int i = 1; i <= MaxClients; i++)
		{
			if ((index = g_UpgradePack_aUsed[i].FindValue(entRef)) != -1)
			{
				g_UpgradePack_aUsed[i].Erase(index);
			}
		}
		AcceptEntityInput(entRef, "Kill");
		return;
	}

	if (g_UpgradePack_hDeleteTimer[entity] == null)
	{
		DataPack hPack;
		g_UpgradePack_hDeleteTimer[entity] = CreateDataTimer(UPGRADEPACK_CLEAR_TIME, UpgradePack_Timer_RemoveEntity, hPack);
		hPack.WriteCell(entity);
		hPack.WriteCell(EntIndexToEntRef(entity));
	}
}

static Action UpgradePack_Timer_RemoveEntity(Handle timer, DataPack hPack)
{
	hPack.Reset();
	int index = hPack.ReadCell();
	int entity = EntRefToEntIndex(hPack.ReadCell());
	g_UpgradePack_hDeleteTimer[index] = null;
	if (entity != INVALID_ENT_REFERENCE)
	{
		RemoveEntity(entity);
	}
	return Plugin_Continue;
}

static bool UpgradePack_IsSurvivor(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client) && GetClientTeam(client) == 2;
}

static bool UpgradePack_IsValidEntityIndex(int entity)
{
	return MaxClients + 1 <= entity <= UPGRADEPACK_MAXENTITIES;
}
