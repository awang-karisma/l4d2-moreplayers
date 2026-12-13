/*
 * Module map_tank: map-scripted tanks (info_zombie_spawn with a tank population,
 * commentary_zombie_spawner "tank"; e.g. The Sacrifice's train tank, the docks trap)
 * don't spawn when every client slot is taken, which happens with 8+ survivors, and
 * the map softlocks. When such a spawn fails, free a slot from a special-infected
 * bot and spawn the tank again, if needed without the director's limits.
 *
 * Upstream: [L4D1/2] 地图机关tank生成修复 (l4d2_maptankfix) 1.6-2026/10/25 by 洛琪, Harry
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_maptankfix
 *         + the tank path of [L4D1/2] Manual-Spawn Special Infected
 *           (spawn_infected_nolimit) 1.6h-2026/7/23 by Shadowysn, ProdigySim, Harry
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/spawn_infected_nolimit
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Changes from upstream:
 *   - NoLimit_CreateInfected("tank", ...) is MapTank_CreateTankNoLimit, a port of
 *     spawn_infected_nolimit's CreateInfected for the tank on Linux L4D2 (direct
 *     NextBotCreatePlayerBot<Tank> symbol; no jump table). Its other classes, the
 *     sm_dzspawn/sm_mdzs commands and its natives aren't ported.
 *   - Versus-only code isn't ported: giving the tank to a dead human infected
 *     player (L4D_State_Transition/BecomeGhost/SetClass/MaterializeFromGhost).
 *   - The AcceptInput offset is our gamedata's CBaseEntity::AcceptInput (upstream
 *     reads Left4DHooks' gamedata file).
 *   - l4d2_maptankfix_enable is l4d2mp_fix_map_tank (read at start). The MaxClients
 *     warnings are covered by core/toolz.sp's slot budget.
 *   - The Left4DHooks forwards are implemented once here and do nothing unless the
 *     module is active. L4D1 branches removed; functions prefixed MapTank_.
 */

#define MAPTANK_ZOMBIECLASS_TANK 8
#define MAPTANK_MAXENTITIES      2048
#define MAPTANK_MODEL            "models/infected/hulk.mdl"

enum MapTank_SpawnType
{
	MapTank_None,
	MapTank_InfoZombieSpawn,
	MapTank_CommentaryZombieSpawner
}

static Handle g_MapTank_hCreateTank;
static DynamicHook g_MapTank_hAcceptInput;
static ArrayList g_MapTank_aEntList; // spawner refs whose tank failed and is being retried

static MapTank_SpawnType g_MapTank_eEntityType[MAPTANK_MAXENTITIES + 1];
static bool g_MapTank_bSpawnTankAlready[MAPTANK_MAXENTITIES + 1];
static bool g_MapTank_bInputAgain;
static bool g_MapTank_bCurrentAcceptInput;
static int g_MapTank_iCurrentSpawnTankEntRef = INVALID_ENT_REFERENCE;
static int g_MapTank_iTankToSpawnerRef[MAXPLAYERS + 1];
static float g_MapTank_fProtectTime[MAXPLAYERS + 1];

bool MapTank_Setup(GameData gd, char[] error, int maxlen)
{
	int offset;
	if (!MP_GD_GetOffset(gd, "CBaseEntity::AcceptInput", offset, error, maxlen))
	{
		return false;
	}

	g_MapTank_hAcceptInput = new DynamicHook(offset, HookType_Entity, ReturnType_Bool, ThisPointer_CBaseEntity);
	g_MapTank_hAcceptInput.AddParam(HookParamType_CharPtr);
	g_MapTank_hAcceptInput.AddParam(HookParamType_CBaseEntity);
	g_MapTank_hAcceptInput.AddParam(HookParamType_CBaseEntity);
	g_MapTank_hAcceptInput.AddParam(HookParamType_Object, 20, DHookPass_ByVal | DHookPass_ODTOR | DHookPass_OCTOR | DHookPass_OASSIGNOP);
	g_MapTank_hAcceptInput.AddParam(HookParamType_Int);

	if (!MP_GD_StartSDKCall(gd, SDKCall_Static, SDKConf_Signature, "NextBotCreatePlayerBot<Tank>", error, maxlen))
	{
		return false;
	}
	PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
	PrepSDKCall_SetReturnInfo(SDKType_CBasePlayer, SDKPass_Pointer);
	g_MapTank_hCreateTank = EndPrepSDKCall();
	if (g_MapTank_hCreateTank == null)
	{
		strcopy(error, maxlen, "could not create the NextBotCreatePlayerBot<Tank> SDKCall");
		return false;
	}
	return true;
}

bool MapTank_Enable(char[] error, int maxlen)
{
	#pragma unused error
	#pragma unused maxlen
	MapTank_ResetRound();
	HookEvent("round_start", MapTank_Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_spawn", MapTank_Event_PlayerSpawn);
	HookEvent("player_team", MapTank_Event_PlayerTeam);
	HookEvent("player_death", MapTank_Event_PlayerDeath);
	MapTank_OnMapStart();
	return true;
}

void MapTank_OnMapStart()
{
	PrecacheModel(MAPTANK_MODEL, true);
}

void MapTank_OnEntityCreated(int entity, const char[] classname)
{
	if (entity <= MaxClients || entity > MAPTANK_MAXENTITIES)
	{
		return;
	}

	g_MapTank_bSpawnTankAlready[entity] = false;
	g_MapTank_eEntityType[entity] = MapTank_None;
	if (classname[0] == 'c' && StrEqual(classname, "commentary_zombie_spawner"))
	{
		g_MapTank_eEntityType[entity] = MapTank_CommentaryZombieSpawner;
		RequestFrame(MapTank_NextFrame_CommentaryZombieSpawner, EntIndexToEntRef(entity));
	}
	else if (classname[0] == 'i' && StrEqual(classname, "info_zombie_spawn"))
	{
		g_MapTank_eEntityType[entity] = MapTank_InfoZombieSpawn;
		RequestFrame(MapTank_NextFrame_InfoZombieSpawn, EntIndexToEntRef(entity));
	}
}

static void MapTank_NextFrame_CommentaryZombieSpawner(int ref)
{
	int entity = EntRefToEntIndex(ref);
	if (entity == INVALID_ENT_REFERENCE)
	{
		return;
	}
	g_MapTank_hAcceptInput.HookEntity(Hook_Pre, entity, MapTank_AcceptInputPre);
	g_MapTank_hAcceptInput.HookEntity(Hook_Post, entity, MapTank_AcceptInputPost);
	HookSingleEntityOutput(entity, "OnSpawnedZombieDeath", MapTank_OnSpawnedZombieDeath);
}

static void MapTank_NextFrame_InfoZombieSpawn(int ref)
{
	int entity = EntRefToEntIndex(ref);
	if (entity == INVALID_ENT_REFERENCE)
	{
		return;
	}

	static char population[50];
	GetEntPropString(entity, Prop_Data, "m_szPopulation", population, sizeof(population));
	if (StrEqual(population, "tank", false) || StrEqual(population, "river_docks_trap", false))
	{
		g_MapTank_hAcceptInput.HookEntity(Hook_Pre, entity, MapTank_AcceptInputPre);
		g_MapTank_hAcceptInput.HookEntity(Hook_Post, entity, MapTank_AcceptInputPost);
	}
}

static void MapTank_ResetRound()
{
	delete g_MapTank_aEntList;
	g_MapTank_aEntList = new ArrayList();
	g_MapTank_iCurrentSpawnTankEntRef = INVALID_ENT_REFERENCE;
	for (int i = 1; i <= MaxClients; i++)
	{
		g_MapTank_iTankToSpawnerRef[i] = INVALID_ENT_REFERENCE;
	}
}

static void MapTank_Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	MapTank_ResetRound();
}

// A tank spawned while a spawner's input runs (or is retried): it belongs to that spawner.
static void MapTank_Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!client || !IsClientInGame(client) || GetClientTeam(client) != L4D_TEAM_INFECTED || !IsPlayerAlive(client)
		|| GetEntProp(client, Prop_Send, "m_zombieClass") != MAPTANK_ZOMBIECLASS_TANK)
	{
		return;
	}
	if (!g_MapTank_bCurrentAcceptInput && !g_MapTank_bInputAgain)
	{
		return;
	}

	// Don't free a slot from this tank for the next 10 s.
	g_MapTank_fProtectTime[client] = GetEngineTime() + 10.0;
	int ent = EntRefToEntIndex(g_MapTank_iCurrentSpawnTankEntRef);
	if (ent != INVALID_ENT_REFERENCE)
	{
		g_MapTank_bSpawnTankAlready[ent] = true;
		if (g_MapTank_eEntityType[ent] == MapTank_CommentaryZombieSpawner)
		{
			g_MapTank_iTankToSpawnerRef[client] = g_MapTank_iCurrentSpawnTankEntRef;
		}
	}
	MapTank_RemoveValueFromList(g_MapTank_iCurrentSpawnTankEntRef);
}

// A tank from a commentary_zombie_spawner leaving the infected team counts as its death.
static void MapTank_Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client && IsClientInGame(client) && event.GetInt("oldteam") == 3
		&& GetEntProp(client, Prop_Send, "m_zombieClass") == MAPTANK_ZOMBIECLASS_TANK)
	{
		int ent = EntRefToEntIndex(g_MapTank_iTankToSpawnerRef[client]);
		if (ent != INVALID_ENT_REFERENCE)
		{
			FireEntityOutput(ent, "OnSpawnedZombieDeath", client, 0.0);
		}
		g_MapTank_iTankToSpawnerRef[client] = INVALID_ENT_REFERENCE;
	}
}

static void MapTank_Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client && IsClientInGame(client) && GetClientTeam(client) == L4D_TEAM_INFECTED
		&& GetEntProp(client, Prop_Send, "m_zombieClass") == MAPTANK_ZOMBIECLASS_TANK)
	{
		RequestFrame(MapTank_NextFrame_PlayerDeath, client);
	}
}

// A tank we spawned ourselves didn't come from the spawner, so fire its output.
static void MapTank_NextFrame_PlayerDeath(int tank)
{
	int ent = EntRefToEntIndex(g_MapTank_iTankToSpawnerRef[tank]);
	if (ent != INVALID_ENT_REFERENCE)
	{
		FireEntityOutput(ent, "OnSpawnedZombieDeath", tank, 0.0);
	}
	g_MapTank_iTankToSpawnerRef[tank] = INVALID_ENT_REFERENCE;
}

static void MapTank_OnSpawnedZombieDeath(const char[] output, int caller, int activator, float delay)
{
	if (activator > 0 && activator <= MaxClients)
	{
		g_MapTank_iTankToSpawnerRef[activator] = INVALID_ENT_REFERENCE;
	}
}

// Order of events: AcceptInput pre -> L4D_OnSpawnTank -> player_spawn ->
// L4D_OnSpawnTank_Post -> AcceptInput post. With no free slot: AcceptInput pre ->
// L4D_OnSpawnTank -> AcceptInput post (no player_spawn).
static MRESReturn MapTank_AcceptInputPre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
	if (g_MapTank_bInputAgain || g_MapTank_bSpawnTankAlready[pThis])
	{
		return MRES_Ignored;
	}

	if (g_MapTank_eEntityType[pThis] == MapTank_InfoZombieSpawn)
	{
		static char sCommand[64];
		hParams.GetString(1, sCommand, sizeof(sCommand));
		if (strcmp(sCommand, "SpawnZombie", false) != 0)
		{
			return MRES_Ignored;
		}
	}
	else if (g_MapTank_eEntityType[pThis] == MapTank_CommentaryZombieSpawner)
	{
		char result[64];
		hParams.GetObjectVarString(4, 0, ObjectValueType_String, result, sizeof(result));
		if (strncmp(result, "tank", 4, false) != 0)
		{
			return MRES_Ignored;
		}
	}
	else
	{
		return MRES_Ignored;
	}

	g_MapTank_iCurrentSpawnTankEntRef = EntIndexToEntRef(pThis);
	g_MapTank_bCurrentAcceptInput = true;
	return MRES_Ignored;
}

static MRESReturn MapTank_AcceptInputPost(int pThis, DHookReturn hReturn, DHookParam hParams)
{
	if (!g_MapTank_bInputAgain)
	{
		g_MapTank_bCurrentAcceptInput = false;
	}
	return MRES_Ignored;
}

public Action L4D_OnSpawnTank(const float vecPos[3], const float vecAng[3])
{
	if (!MP_IsModuleActive(Module_MapTank) || !g_MapTank_bCurrentAcceptInput)
	{
		return Plugin_Continue;
	}

	int ent = EntRefToEntIndex(g_MapTank_iCurrentSpawnTankEntRef);
	if (ent == INVALID_ENT_REFERENCE || g_MapTank_eEntityType[ent] == MapTank_None)
	{
		return Plugin_Continue;
	}

	// Check shortly whether the tank appeared; player_spawn removes it from the list.
	MapTank_PushValueInList(g_MapTank_iCurrentSpawnTankEntRef);
	float vPos[3];
	GetEntPropVector(ent, Prop_Data, "m_vecAbsOrigin", vPos);
	MapTank_ScheduleCheck(g_MapTank_iCurrentSpawnTankEntRef, vPos);
	return Plugin_Continue;
}

// Another plugin blocked the spawn: that's deliberate, don't retry.
public void L4D_OnSpawnTank_PostHandled(int client, const float vecPos[3], const float vecAng[3])
{
	if (MP_IsModuleActive(Module_MapTank) && g_MapTank_bCurrentAcceptInput)
	{
		MapTank_RemoveValueFromList(g_MapTank_iCurrentSpawnTankEntRef);
	}
}

static void MapTank_ScheduleCheck(int ref, const float vPos[3])
{
	DataPack hPack;
	CreateDataTimer(0.1, MapTank_Timer_CheckIfSpawnSuccess, hPack);
	hPack.WriteCell(ref);
	hPack.WriteFloatArray(vPos, 3);
}

static Action MapTank_Timer_CheckIfSpawnSuccess(Handle timer, DataPack hPack)
{
	hPack.Reset();
	float vPos[3];
	int ref = hPack.ReadCell();
	hPack.ReadFloatArray(vPos, sizeof(vPos));

	if (g_MapTank_aEntList.FindValue(ref) < 0)
	{
		return Plugin_Continue; // spawned
	}

	MapTank_TryReleaseSlotFromSpecial();

	DataPack hPack2;
	CreateDataTimer(0.1, MapTank_Timer_LaterSpawnTank, hPack2);
	hPack2.WriteCell(ref);
	hPack2.WriteFloatArray(vPos, sizeof(vPos));
	return Plugin_Continue;
}

// Free a client slot, least disruptive first: a dead SI bot (not a spitter, whose
// acid would vanish), then a live SI bot that pins nobody, then any SI bot, then an
// unprotected tank bot.
static void MapTank_TryReleaseSlotFromSpecial()
{
	for (int client = 1; client <= MaxClients; client++)
	{
		if (MapTank_IsSpecialBot(client) && !IsPlayerAlive(client) && !IsClientInKickQueue(client)
			&& GetEntProp(client, Prop_Send, "m_zombieClass") != 4)
		{
			KickClient(client);
			return;
		}
	}

	for (int client = 1; client <= MaxClients; client++)
	{
		if (MapTank_IsSpecialBot(client) && !IsClientInKickQueue(client)
			&& GetEntProp(client, Prop_Send, "m_zombieClass") < MAPTANK_ZOMBIECLASS_TANK
			&& L4D_GetPinnedSurvivor(client) <= 0)
		{
			ForcePlayerSuicide(client);
			KickClient(client);
			return;
		}
	}

	for (int client = 1; client <= MaxClients; client++)
	{
		if (MapTank_IsSpecialBot(client) && !IsClientInKickQueue(client)
			&& GetEntProp(client, Prop_Send, "m_zombieClass") < MAPTANK_ZOMBIECLASS_TANK)
		{
			int jockey = GetEntPropEnt(client, Prop_Send, "m_jockeyAttacker");
			if (jockey != -1)
			{
				MapTank_CheatCommand(jockey, "dismount");
			}
			ForcePlayerSuicide(client);
			KickClient(client);
			return;
		}
	}

	float now = GetEngineTime();
	for (int client = 1; client <= MaxClients; client++)
	{
		if (MapTank_IsSpecialBot(client) && !IsClientInKickQueue(client)
			&& GetEntProp(client, Prop_Send, "m_zombieClass") == MAPTANK_ZOMBIECLASS_TANK
			&& g_MapTank_fProtectTime[client] <= now)
		{
			ForcePlayerSuicide(client);
			KickClient(client, "for l4d2_maptankfix");
			return;
		}
	}
}

static Action MapTank_Timer_LaterSpawnTank(Handle timer, DataPack hPack)
{
	hPack.Reset();
	float vPos[3];
	int ref = hPack.ReadCell();
	hPack.ReadFloatArray(vPos, sizeof(vPos));

	int ent = EntRefToEntIndex(ref);
	int tank = 0;
	if (ent == INVALID_ENT_REFERENCE)
	{
		tank = MapTank_CreateTankNoLimit(vPos);
	}
	else
	{
		GetEntPropVector(ent, Prop_Data, "m_vecAbsOrigin", vPos);

		// Fire the spawner's input again now that a slot is free.
		g_MapTank_iCurrentSpawnTankEntRef = ref;
		g_MapTank_bInputAgain = true;
		if (g_MapTank_eEntityType[ent] == MapTank_CommentaryZombieSpawner)
		{
			SetVariantString("tank");
		}
		AcceptEntityInput(ent, "SpawnZombie"); // player_spawn removes ref from the list on success
		g_MapTank_bInputAgain = false;
		if (g_MapTank_aEntList.FindValue(ref) < 0)
		{
			return Plugin_Continue;
		}

		tank = MapTank_CreateTankNoLimit(vPos);
		if (tank > 0)
		{
			if (g_MapTank_eEntityType[ent] == MapTank_CommentaryZombieSpawner)
			{
				g_MapTank_iTankToSpawnerRef[tank] = ref;
			}
			// Some maps fire the same spawner again: don't spawn a second tank.
			g_MapTank_bSpawnTankAlready[ent] = true;
		}
	}

	if (tank > 0)
	{
		MapTank_RemoveValueFromList(ref);
	}
	else
	{
		MapTank_ScheduleCheck(ref, vPos); // still no slot: free one and try again
	}
	return Plugin_Continue;
}

// spawn_infected_nolimit's CreateInfected for "tank" (variant model 1). Returns the
// tank's client index, or 0 / -1 if it couldn't be created.
static int MapTank_CreateTankNoLimit(const float pos[3])
{
	if (GetClientCount(false) >= MaxClients)
	{
		return 0;
	}

	int bot = SDKCall(g_MapTank_hCreateTank, "Tank Bot");
	if (bot <= 0 || bot > MaxClients || !IsClientInGame(bot))
	{
		return -1;
	}

	ChangeClientTeam(bot, 3);
	SetEntProp(bot, Prop_Send, "m_usSolidFlags", 16);
	SetEntProp(bot, Prop_Send, "movetype", 2);
	SetEntProp(bot, Prop_Send, "deadflag", 0);
	SetEntProp(bot, Prop_Send, "m_lifeState", 0);
	SetEntProp(bot, Prop_Send, "m_iObserverMode", 0);
	SetEntProp(bot, Prop_Send, "m_iPlayerState", 0);
	SetEntProp(bot, Prop_Send, "m_zombieState", 0);
	DispatchSpawn(bot);
	ActivateEntity(bot);
	SetEntityModel(bot, MAPTANK_MODEL);
	TeleportEntity(bot, pos, NULL_VECTOR, NULL_VECTOR);
	return bot;
}

static bool MapTank_IsSpecialBot(int client)
{
	return IsClientInGame(client) && GetClientTeam(client) == L4D_TEAM_INFECTED && IsFakeClient(client);
}

static void MapTank_PushValueInList(int value)
{
	if (g_MapTank_aEntList.FindValue(value) < 0)
	{
		g_MapTank_aEntList.Push(value);
	}
}

static void MapTank_RemoveValueFromList(int value)
{
	int index = g_MapTank_aEntList.FindValue(value);
	if (index >= 0)
	{
		g_MapTank_aEntList.Erase(index);
	}
}

static void MapTank_CheatCommand(int client, const char[] command)
{
	int flagBits = GetUserFlagBits(client);
	int cmdFlags = GetCommandFlags(command);
	SetUserFlagBits(client, ADMFLAG_ROOT);
	SetCommandFlags(command, cmdFlags & ~FCVAR_CHEAT);
	FakeClientCommand(client, "%s", command);
	if (IsClientConnected(client))
	{
		SetUserFlagBits(client, flagBits);
	}
	SetCommandFlags(command, cmdFlags);
}
