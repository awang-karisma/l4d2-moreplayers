/*
 * Module defib: the defibrillator looks up the dead survivor by character, so with
 * duplicate characters it revives the wrong one (or a living one, and nobody).
 * Revive the owner of the death model that was used instead.
 *
 * Upstream: [L4D2]Defib_Fix 2.0.1 by Lux (LuxLuma)
 *           https://forums.alliedmods.net/showthread.php?t=315483
 * License:  GPL-3.0-or-later. Copyright (C) 2019 LuxLuma
 *
 * Changes from upstream:
 *   - The L4D2_OnSurvivorDeathModelCreated(client, deathModel) forward is kept, so
 *     plugins written against Defib_Fix.inc still get it. The "Defib_Fix" library
 *     isn't registered: it's how the conflict guard recognises the original plugin.
 *   - DeathModelCreatePre returns MRES_Ignored (upstream fell off the end).
 *   - Legacy DHooks calls replaced by the methodmap API; functions prefixed Defib_.
 */

static DynamicHook g_Defib_hOnActionComplete;
static DynamicHook g_Defib_hOnStartAction;
static DynamicDetour g_Defib_hGetPlayerByCharacter;
static DynamicDetour g_Defib_hDeathModelCreate;
static GlobalForward g_Defib_fwdDeathModelCreated;

static bool g_Defib_bFixChar;
static int g_Defib_iCurrentDeathModel;
static int g_Defib_iDeathModelOwner[2048 + 1];
static int g_Defib_iTempClient;

bool Defib_Setup(GameData gd, char[] error, int maxlen)
{
	if (!MP_Detour_Setup(gd, "l4d2mp::CTerrorPlayer::GetPlayerByCharacter", g_Defib_hGetPlayerByCharacter, error, maxlen)
		|| !MP_Detour_Setup(gd, "l4d2mp::CSurvivorDeathModel::Create", g_Defib_hDeathModelCreate, error, maxlen))
	{
		return false;
	}

	g_Defib_hOnActionComplete = DynamicHook.FromConf(gd, "l4d2mp::CItemDefibrillator::OnActionComplete");
	g_Defib_hOnStartAction = DynamicHook.FromConf(gd, "l4d2mp::CItemDefibrillator::OnStartAction");
	if (g_Defib_hOnActionComplete == null || g_Defib_hOnStartAction == null)
	{
		strcopy(error, maxlen, "virtual hooks CItemDefibrillator::OnActionComplete/OnStartAction could not be created");
		return false;
	}
	return true;
}

bool Defib_Enable(char[] error, int maxlen)
{
	g_Defib_fwdDeathModelCreated = new GlobalForward("L4D2_OnSurvivorDeathModelCreated", ET_Event, Param_Cell, Param_Cell);

	return MP_Detour_Enable(g_Defib_hGetPlayerByCharacter, Hook_Pre, Defib_GetPlayerByCharacter, error, maxlen)
		&& MP_Detour_Enable(g_Defib_hDeathModelCreate, Hook_Pre, Defib_DeathModelCreatePre, error, maxlen)
		&& MP_Detour_Enable(g_Defib_hDeathModelCreate, Hook_Post, Defib_DeathModelCreatePost, error, maxlen);
}

void Defib_OnEntityCreated(int entity, const char[] classname)
{
	if (classname[0] != 'w' || !StrEqual(classname, "weapon_defibrillator", false))
	{
		return;
	}

	g_Defib_hOnActionComplete.HookEntity(Hook_Pre, entity, Defib_OnActionCompletePre);
	g_Defib_hOnActionComplete.HookEntity(Hook_Post, entity, Defib_OnActionCompletePost);
	g_Defib_hOnStartAction.HookEntity(Hook_Pre, entity, Defib_OnStartActionPre);
}

void Defib_OnEntityDestroyed(int entity)
{
	if (entity >= 1 && entity < sizeof(g_Defib_iDeathModelOwner))
	{
		g_Defib_iDeathModelOwner[entity] = 0;
	}
}

static MRESReturn Defib_OnActionCompletePre(DHookReturn hReturn, DHookParam hParams)
{
	int iDeathModel = hParams.Get(2);
	if (!iDeathModel)
	{
		return MRES_Ignored;
	}

	if (Defib_IsAllSurvivorsAlive()) // rare case
	{
		Defib_KillAllDeathModels();
		hReturn.Value = 0;
		return MRES_Supercede;
	}

	g_Defib_iCurrentDeathModel = iDeathModel;
	g_Defib_bFixChar = true;
	return MRES_Ignored;
}

static MRESReturn Defib_OnActionCompletePost(DHookReturn hReturn, DHookParam hParams)
{
	if (Defib_IsAllSurvivorsAlive())
	{
		Defib_KillAllDeathModels();
	}
	g_Defib_bFixChar = false; // just in case
	return MRES_Ignored;
}

static MRESReturn Defib_GetPlayerByCharacter(DHookReturn hReturn, DHookParam hParams)
{
	if (!g_Defib_bFixChar)
	{
		return MRES_Ignored;
	}
	g_Defib_bFixChar = false;

	// The owner of the death model, if they're still dead.
	static int iChar[MAXPLAYERS + 1];
	int iCurrentChar = GetClientOfUserId(g_Defib_iDeathModelOwner[g_Defib_iCurrentDeathModel]);
	if (iCurrentChar > 0 && IsClientInGame(iCurrentChar) && !IsPlayerAlive(iCurrentChar) && GetClientTeam(iCurrentChar) == 2)
	{
		hReturn.Value = iCurrentChar;
		return MRES_Supercede;
	}

	// Otherwise a dead survivor with the requested character.
	iCurrentChar = hParams.Get(1);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsPlayerAlive(i) && GetClientTeam(i) == 2)
		{
			iChar[i] = GetEntProp(i, Prop_Send, "m_survivorCharacter", 1);
			if (iCurrentChar == iChar[i])
			{
				hReturn.Value = i;
				return MRES_Supercede;
			}
		}
		else
		{
			iChar[i] = -1;
		}
	}

	// Otherwise the same character in internal numbering, or any dead survivor.
	int iFoundPlayer;
	iCurrentChar = Defib_ConvertToInternalCharacter(iCurrentChar);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (iChar[i] != -1)
		{
			iFoundPlayer = i; // fallback in case no one matches
		}
		if (iCurrentChar == iChar[i])
		{
			iFoundPlayer = i;
			break;
		}
	}

	if (!iFoundPlayer)
	{
		return MRES_Ignored; // better safe than sorry
	}
	hReturn.Value = iFoundPlayer;
	return MRES_Supercede;
}

static MRESReturn Defib_OnStartActionPre(DHookReturn hReturn, DHookParam hParams)
{
	if (Defib_IsAllSurvivorsAlive())
	{
		Defib_KillAllDeathModels();
		hReturn.Value = 0;
		return MRES_Supercede;
	}
	return MRES_Ignored;
}

static MRESReturn Defib_DeathModelCreatePre(int pThis)
{
	g_Defib_iTempClient = pThis;
	return MRES_Ignored;
}

static MRESReturn Defib_DeathModelCreatePost(int pThis, DHookReturn hReturn)
{
	int iDeathModel = hReturn.Value;
	if (!iDeathModel)
	{
		return MRES_Ignored;
	}

	float vPos[3];
	GetClientAbsOrigin(g_Defib_iTempClient, vPos);
	TeleportEntity(iDeathModel, vPos, NULL_VECTOR, NULL_VECTOR);
	g_Defib_iDeathModelOwner[iDeathModel] = GetClientUserId(g_Defib_iTempClient);

	Call_StartForward(g_Defib_fwdDeathModelCreated);
	Call_PushCell(g_Defib_iTempClient);
	Call_PushCell(iDeathModel);
	Call_Finish();
	return MRES_Ignored;
}

// L4D1 survivors (4-7) to the L4D2 character with the same slot; 9 -> 8.
static int Defib_ConvertToInternalCharacter(int iChar)
{
	switch (iChar)
	{
		case 4: return 0;
		case 5: return 1;
		case 6: return 3;
		case 7: return 2;
		case 9: return 8;
	}
	return iChar; // some servers use character 8 or 9; revive those too
}

static bool Defib_IsAllSurvivorsAlive()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsPlayerAlive(i) && GetClientTeam(i) == 2)
		{
			return false;
		}
	}
	return true;
}

static void Defib_KillAllDeathModels()
{
	int i = INVALID_ENT_REFERENCE;
	while ((i = FindEntityByClassname(i, "survivor_death_model")) != INVALID_ENT_REFERENCE)
	{
		AcceptEntityInput(i, "Kill");
	}
}
