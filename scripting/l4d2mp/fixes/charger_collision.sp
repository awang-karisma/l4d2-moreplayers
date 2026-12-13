/*
 * Module charger_collision: a charging Charger marks survivors it has hit by
 * character, so with duplicate characters only one of them is knocked away. Patch
 * out the per-character mark and track hits per client instead.
 *
 * Upstream: [L4D2]Charger_Collision_Patch 2.0.1 by Lux (LuxLuma)
 *           https://forums.alliedmods.net/showthread.php?t=315482
 * License:  GPL-3.0-or-later. Copyright (C) 2022 LuxLuma
 *
 * Changes from upstream:
 *   - Source Scramble MemoryPatch replaced by core/patch.sp (charger_collision:mark_survivor).
 *   - CBaseEntity::SetAbsVelocity is Left4DHooks' SetAbsVelocity stock, so the
 *     signature isn't in our gamedata.
 *   - The OnPluginStart loop over connected clients isn't ported (never late-loaded).
 *   - Legacy DHooks calls replaced by the methodmap API; functions prefixed ChargerCollision_.
 */

#define CHARGERCOLLISION_IMPACT_SND_INTERVAL 0.1

enum struct ChargerCollision_Charge
{
	float m_NextImpactSND;
	bool m_MarkHit[MAXPLAYERS + 1];

	void Reset()
	{
		this.m_NextImpactSND = 0.0;
		for (int i = 0; i <= MAXPLAYERS; ++i)
		{
			this.m_MarkHit[i] = false;
		}
	}
}

static ChargerCollision_Charge g_ChargerCollision_Charge[MAXPLAYERS + 1];
static DynamicDetour g_ChargerCollision_hThrow;
static int g_ChargerCollision_iPatch = -1;

bool ChargerCollision_Setup(GameData gd, char[] error, int maxlen)
{
	if (!MP_Detour_Setup(gd, "l4d2mp::ThrowImpactedSurvivor", g_ChargerCollision_hThrow, error, maxlen))
	{
		return false;
	}
	g_ChargerCollision_iPatch = MP_Patch_Setup(gd, "charger_collision:mark_survivor", error, maxlen);
	return g_ChargerCollision_iPatch != -1;
}

bool ChargerCollision_Enable(char[] error, int maxlen)
{
	if (!MP_Detour_Enable(g_ChargerCollision_hThrow, Hook_Pre, ChargerCollision_ThrowImpactedSurvivor, error, maxlen)
		|| !MP_Patch_Apply(g_ChargerCollision_iPatch, error, maxlen))
	{
		return false;
	}

	HookEvent("round_start", ChargerCollision_Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("charger_charge_start", ChargerCollision_ClearMarkedSurvivors, EventHookMode_Pre);
	HookEvent("charger_charge_end", ChargerCollision_ClearMarkedSurvivors, EventHookMode_Pre);
	AddNormalSoundHook(ChargerCollision_ImpactSNDHook);
	return true;
}

void ChargerCollision_OnClientPutInServer(int client)
{
	SDKHook(client, SDKHook_SpawnPost, ChargerCollision_OnSpawnPost);
}

static MRESReturn ChargerCollision_ThrowImpactedSurvivor(DHookReturn hReturn, DHookParam hParams)
{
	int iCharger = hParams.Get(1);
	int iVictim = hParams.Get(2);
	bool ShouldDamage = hParams.Get(4);

	// Sanity checks; anything unexpected is left to the game.
	if (!ShouldDamage)
	{
		return MRES_Ignored;
	}
	if (iCharger < 1 || iCharger > MaxClients || GetClientTeam(iCharger) != 3 || !IsPlayerAlive(iCharger))
	{
		return MRES_Ignored;
	}

	int iAbility = GetEntPropEnt(iCharger, Prop_Send, "m_customAbility");
	if (iAbility == -1 || !HasEntProp(iAbility, Prop_Send, "m_isCharging"))
	{
		return MRES_Ignored;
	}
	if (!GetEntProp(iAbility, Prop_Send, "m_isCharging", 1))
	{
		return MRES_Ignored;
	}

	int iCarryVictim = GetEntPropEnt(iCharger, Prop_Send, "m_carryVictim");
	if (iCarryVictim == -1)
	{
		hReturn.Value = 1;
		return MRES_Supercede;
	}

	if (iCarryVictim == iVictim)
	{
		g_ChargerCollision_Charge[iCharger].m_NextImpactSND = GetGameTime() + CHARGERCOLLISION_IMPACT_SND_INTERVAL;
		hReturn.Value = 1;
		return MRES_Supercede;
	}

	// Zero the velocity so the impulse doesn't add to the current one.
	static float vecNoVel[3] = { 0.0, 0.0, 0.0 };
	SetAbsVelocity(iVictim, vecNoVel);
	g_ChargerCollision_Charge[iCharger].m_NextImpactSND = GetGameTime() + CHARGERCOLLISION_IMPACT_SND_INTERVAL;

	// Already hit during this charge: throw, but no damage.
	if (g_ChargerCollision_Charge[iCharger].m_MarkHit[iVictim])
	{
		hParams.Set(4, false);
		hReturn.Value = 1;
		return MRES_ChangedHandled;
	}

	g_ChargerCollision_Charge[iCharger].m_MarkHit[iVictim] = true;
	return MRES_Ignored;
}

// Several impacts at once would stack the smash sound.
static Action ChargerCollision_ImpactSNDHook(int clients[MAXPLAYERS], int &numClients, char sample[PLATFORM_MAX_PATH], int &iCharger, int &channel, float &volume, int &level, int &pitch, int &flags, char soundEntry[PLATFORM_MAX_PATH], int &seed)
{
	if (iCharger < 1 || iCharger > MaxClients || !IsClientInGame(iCharger) || GetClientTeam(iCharger) != 3 || !IsPlayerAlive(iCharger))
	{
		return Plugin_Continue;
	}

	int iAbility = GetEntPropEnt(iCharger, Prop_Send, "m_customAbility");
	if (iAbility == -1 || !HasEntProp(iAbility, Prop_Send, "m_isCharging"))
	{
		return Plugin_Continue;
	}
	if (!GetEntProp(iAbility, Prop_Send, "m_isCharging", 1))
	{
		return Plugin_Continue;
	}

	if (g_ChargerCollision_Charge[iCharger].m_NextImpactSND > GetGameTime()
		&& StrContains(sample, "player/charger/hit/charger_smash_0", false) != -1)
	{
		return Plugin_Handled;
	}
	return Plugin_Continue;
}

static void ChargerCollision_OnSpawnPost(int client)
{
	g_ChargerCollision_Charge[client].Reset();
	for (int i = 0; i <= MAXPLAYERS; ++i)
	{
		g_ChargerCollision_Charge[i].m_MarkHit[client] = false;
	}
}

static void ChargerCollision_Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	for (int i = 0; i <= MAXPLAYERS; ++i)
	{
		g_ChargerCollision_Charge[i].Reset();
	}
}

static void ChargerCollision_ClearMarkedSurvivors(Event event, const char[] name, bool dontBroadcast)
{
	int iCharger = GetClientOfUserId(event.GetInt("userid"));
	if (iCharger < 1)
	{
		return;
	}
	for (int i = 0; i <= MAXPLAYERS; ++i)
	{
		g_ChargerCollision_Charge[iCharger].m_MarkHit[i] = false;
	}
}
