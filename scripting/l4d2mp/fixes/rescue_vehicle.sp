/*
 * Module rescue_vehicle: when the finale rescue vehicle leaves, survivors beyond
 * the fourth can die, fall out, or not count as rescued, because the map has only
 * four info_survivor_position entities. Add positions for every survivor and make
 * the rescued ones invulnerable until the round ends.
 *
 * Upstream: Finale rescue vehicle fix for 5+ survivors (l4d2_rescue_vehicle_multi)
 *           1.2h-2026/8/4 by sorallll, edshot99, V10, CanadaRox, Harry
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_rescue_vehicle_multi
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Changes from upstream:
 *   - Versus-only code isn't ported (versus is out of scope for 1.x): the
 *     CTerrorGameRules::CalculateSurvivalMultiplier detour that fixes the versus
 *     score, and killing incapacitated survivors before scoring. So this module
 *     needs no gamedata.
 *   - L4D1 trigger_finale_dlc3 branch removed; functions prefixed RescueVehicle_.
 */

#define RESCUEVEHICLE_ENTITY_SAFE_LIMIT 2000

static bool g_RescueVehicle_bIsSacrificeFinale;
static bool g_RescueVehicle_bFinalEnd;

bool RescueVehicle_Setup(GameData gd, char[] error, int maxlen)
{
	#pragma unused gd
	#pragma unused error
	#pragma unused maxlen
	return true;
}

bool RescueVehicle_Enable(char[] error, int maxlen)
{
	#pragma unused error
	#pragma unused maxlen
	HookEvent("round_start", RescueVehicle_Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("finale_vehicle_leaving", RescueVehicle_Event_FinaleEnd, EventHookMode_Pre);
	HookEvent("finale_win", RescueVehicle_Event_FinaleEnd, EventHookMode_Pre);
	return true;
}

void RescueVehicle_OnEntityCreated(int entity, const char[] classname)
{
	if (classname[0] == 't' && strcmp(classname, "trigger_finale") == 0)
	{
		RequestFrame(RescueVehicle_OnNextFrame_TriggerFinale, EntIndexToEntRef(entity));
	}
}

static void RescueVehicle_OnNextFrame_TriggerFinale(int entityRef)
{
	int entity = EntRefToEntIndex(entityRef);
	if (entity != INVALID_ENT_REFERENCE)
	{
		HookSingleEntityOutput(entity, "FinaleEscapeStarted", RescueVehicle_OnFinaleEscapeStarted);
	}
}

// In a sacrifice finale (The Sacrifice) someone has to die: no god mode there.
static void RescueVehicle_OnFinaleEscapeStarted(const char[] output, int caller, int activator, float delay)
{
	g_RescueVehicle_bIsSacrificeFinale = view_as<bool>(GetEntProp(caller, Prop_Data, "m_bIsSacrificeFinale"));
}

static void RescueVehicle_Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_RescueVehicle_bFinalEnd = false;
	g_RescueVehicle_bIsSacrificeFinale = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
		{
			SDKUnhook(i, SDKHook_OnTakeDamage, RescueVehicle_SurvivorOnTakeDamage);
		}
	}
}

static void RescueVehicle_Event_FinaleEnd(Event event, const char[] name, bool dontBroadcast)
{
	if (g_RescueVehicle_bFinalEnd)
	{
		return;
	}
	g_RescueVehicle_bFinalEnd = true;

	// God mode for survivors who made it (alive, not incapacitated or hanging).
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != 2 || !IsPlayerAlive(i))
		{
			continue;
		}
		if (RescueVehicle_IsIncapacitated(i) || RescueVehicle_IsHangingFromLedge(i))
		{
			continue;
		}
		if (!g_RescueVehicle_bIsSacrificeFinale)
		{
			SDKHook(i, SDKHook_OnTakeDamage, RescueVehicle_SurvivorOnTakeDamage);
		}
	}

	// One info_survivor_position per survivor beyond the map's four, at the first
	// position, so everyone is placed in the vehicle and counted on the credits.
	int entity = FindEntityByClassname(MaxClients + 1, "info_survivor_position");
	if (!IsValidEntity(entity))
	{
		return;
	}

	float vOrigin[3];
	GetEntPropVector(entity, Prop_Send, "m_vecOrigin", vOrigin);
	int iSurvivor = 0;
	static const char sOrder[][] = { "1", "2", "3", "4" };
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != 2)
		{
			continue;
		}
		if (++iSurvivor < 4)
		{
			continue;
		}

		entity = CreateEntityByName("info_survivor_position");
		if (entity == -1)
		{
			break;
		}
		if (entity > RESCUEVEHICLE_ENTITY_SAFE_LIMIT)
		{
			RemoveEntity(entity);
			break;
		}
		DispatchKeyValue(entity, "Order", sOrder[iSurvivor - RoundToFloor(iSurvivor / 4.0) * 4]);
		TeleportEntity(entity, vOrigin, NULL_VECTOR, NULL_VECTOR);
		DispatchSpawn(entity);
	}
}

static Action RescueVehicle_SurvivorOnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (!IsClientInGame(victim) || GetClientTeam(victim) != 2)
	{
		return Plugin_Continue;
	}
	return Plugin_Handled;
}

static bool RescueVehicle_IsIncapacitated(int client)
{
	return view_as<bool>(GetEntProp(client, Prop_Send, "m_isIncapacitated", 1));
}

static bool RescueVehicle_IsHangingFromLedge(int client)
{
	return view_as<bool>(GetEntProp(client, Prop_Send, "m_isHangingFromLedge") || GetEntProp(client, Prop_Send, "m_isFallingFromLedge"));
}
