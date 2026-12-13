/*
 * Module transition_restore: after a map transition the game restores each
 * survivor's saved data (health, items) by character. With duplicate characters
 * players get each other's inventories, and only 4 survivor bots come back.
 * Restore human players by UserId, restore all saved bots, and keep the bots of
 * players still loading from being taken over.
 *
 * Upstream: Transition Restore Fix 1.2.5 by sorallll
 *           https://forums.alliedmods.net/showthread.php?t=336287
 * License:  not stated in the source; published as a SourceMod plugin (GPLv3 terms).
 *
 * Changes from upstream:
 *   - Source Scramble MemoryPatch replaced by core/patch.sp. restore_by_userid is
 *     applied around each CTerrorPlayer::TransitionRestore call as upstream does;
 *     max_restore_bots writes MaxClients - 1 (Linux) as its compare byte at Enable.
 *   - The CDirector address comes from Left4DHooks (L4D_GetPointer(POINTER_DIRECTOR)).
 *   - choose_bot_data is hard-coded to its default 0 (pick bot data by model name).
 *   - precache_all_survivors 1 is set by core for the whole plugin.
 *   - The PlayerSaveData pointer swap is still undone in OnPluginEnd
 *     (Modules_OnPluginEnd), as upstream.
 *   - Functions and globals prefixed TransitionRestore_.
 */

static Handle g_TransitionRestore_hKVGetString;
static Handle g_TransitionRestore_hKVSetString;
static Handle g_TransitionRestore_hIsInTransition;

static DynamicDetour g_TransitionRestore_hRestart;
static DynamicDetour g_TransitionRestore_hTransitionRestore;
static DynamicDetour g_TransitionRestore_hSaveDataRestore;
static DynamicDetour g_TransitionRestore_hIsHumanSpectatorValid;
static DynamicDetour g_TransitionRestore_hFillSlots;

static Address g_TransitionRestore_pSavedPlayersCount;
static Address g_TransitionRestore_pSavedSurvivorBotsCount;
static Address g_TransitionRestore_pSavedLevelRestartSurvivorBotsCount;

static int g_TransitionRestore_iPatchByUserId = -1;
static int g_TransitionRestore_iPatchMaxBots = -1;

static ArrayList g_TransitionRestore_aBotData;
static Address g_TransitionRestore_pThis;
static Address g_TransitionRestore_pData;
static bool g_TransitionRestore_bOnRestart;
static char g_TransitionRestore_sSavedModel[128];
static char g_TransitionRestore_sSavedCharacter[4];

bool TransitionRestore_Setup(GameData gd, char[] error, int maxlen)
{
	if (!MP_GD_GetAddress(gd, "SavedPlayersCount", g_TransitionRestore_pSavedPlayersCount, error, maxlen)
		|| !MP_GD_GetAddress(gd, "SavedSurvivorBotsCount", g_TransitionRestore_pSavedSurvivorBotsCount, error, maxlen)
		|| !MP_GD_GetAddress(gd, "SavedLevelRestartSurvivorBotsCount", g_TransitionRestore_pSavedLevelRestartSurvivorBotsCount, error, maxlen))
	{
		return false;
	}

	if (!MP_GD_StartSDKCall(gd, SDKCall_Raw, SDKConf_Signature, "KeyValues::GetString", error, maxlen))
	{
		return false;
	}
	PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
	PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
	PrepSDKCall_SetReturnInfo(SDKType_String, SDKPass_Pointer);
	g_TransitionRestore_hKVGetString = EndPrepSDKCall();

	if (!MP_GD_StartSDKCall(gd, SDKCall_Raw, SDKConf_Signature, "KeyValues::SetString", error, maxlen))
	{
		return false;
	}
	PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
	PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
	g_TransitionRestore_hKVSetString = EndPrepSDKCall();

	if (!MP_GD_StartSDKCall(gd, SDKCall_Raw, SDKConf_Signature, "CDirector::IsInTransition", error, maxlen))
	{
		return false;
	}
	PrepSDKCall_SetReturnInfo(SDKType_Bool, SDKPass_Plain);
	g_TransitionRestore_hIsInTransition = EndPrepSDKCall();

	if (g_TransitionRestore_hKVGetString == null || g_TransitionRestore_hKVSetString == null || g_TransitionRestore_hIsInTransition == null)
	{
		strcopy(error, maxlen, "could not create the KeyValues/IsInTransition SDKCalls");
		return false;
	}

	if (!MP_Detour_Setup(gd, "l4d2mp::CDirector::Restart", g_TransitionRestore_hRestart, error, maxlen)
		|| !MP_Detour_Setup(gd, "l4d2mp::CTerrorPlayer::TransitionRestore", g_TransitionRestore_hTransitionRestore, error, maxlen)
		|| !MP_Detour_Setup(gd, "l4d2mp::PlayerSaveData::Restore", g_TransitionRestore_hSaveDataRestore, error, maxlen)
		|| !MP_Detour_Setup(gd, "l4d2mp::CDirector::IsHumanSpectatorValid", g_TransitionRestore_hIsHumanSpectatorValid, error, maxlen)
		|| !MP_Detour_Setup(gd, "l4d2mp::CDirectorSessionManager::FillRemainingSurvivorTeamSlotsWithBots", g_TransitionRestore_hFillSlots, error, maxlen))
	{
		return false;
	}

	g_TransitionRestore_iPatchByUserId = MP_Patch_Setup(gd, "transition_restore:restore_by_userid", error, maxlen);
	if (g_TransitionRestore_iPatchByUserId == -1)
	{
		return false;
	}
	g_TransitionRestore_iPatchMaxBots = MP_Patch_Setup(gd, "transition_restore:max_restore_bots", error, maxlen);
	return g_TransitionRestore_iPatchMaxBots != -1;
}

bool TransitionRestore_Enable(char[] error, int maxlen)
{
	g_TransitionRestore_aBotData = new ArrayList();

	// cmp eax, <max bots>: upstream's Linux value is MaxClients - 1.
	MP_Patch_SetByte(g_TransitionRestore_iPatchMaxBots, 2, MaxClients - 1);
	if (!MP_Patch_Apply(g_TransitionRestore_iPatchMaxBots, error, maxlen))
	{
		return false;
	}

	return MP_Detour_Enable(g_TransitionRestore_hRestart, Hook_Pre, TransitionRestore_RestartPre, error, maxlen)
		&& MP_Detour_Enable(g_TransitionRestore_hRestart, Hook_Post, TransitionRestore_RestartPost, error, maxlen)
		&& MP_Detour_Enable(g_TransitionRestore_hTransitionRestore, Hook_Pre, TransitionRestore_TransitionRestorePre, error, maxlen)
		&& MP_Detour_Enable(g_TransitionRestore_hTransitionRestore, Hook_Post, TransitionRestore_TransitionRestorePost, error, maxlen)
		&& MP_Detour_Enable(g_TransitionRestore_hSaveDataRestore, Hook_Pre, TransitionRestore_SaveDataRestorePre, error, maxlen)
		&& MP_Detour_Enable(g_TransitionRestore_hSaveDataRestore, Hook_Post, TransitionRestore_SaveDataRestorePost, error, maxlen)
		&& MP_Detour_Enable(g_TransitionRestore_hIsHumanSpectatorValid, Hook_Pre, TransitionRestore_IsHumanSpectatorValidPre, error, maxlen)
		&& MP_Detour_Enable(g_TransitionRestore_hFillSlots, Hook_Pre, TransitionRestore_FillSlotsPre, error, maxlen);
}

void TransitionRestore_OnPluginEnd()
{
	if (g_TransitionRestore_pThis)
	{
		StoreToAddress(g_TransitionRestore_pThis, g_TransitionRestore_pData, NumberType_Int32);
	}
}

static MRESReturn TransitionRestore_RestartPre(Address pThis, DHookReturn hReturn)
{
	g_TransitionRestore_aBotData.Clear();
	g_TransitionRestore_bOnRestart = true;
	return MRES_Ignored;
}

static MRESReturn TransitionRestore_RestartPost(Address pThis, DHookReturn hReturn)
{
	g_TransitionRestore_bOnRestart = false;
	return MRES_Ignored;
}

// A human survivor whose data was saved under their UserId: restore by UserId.
static MRESReturn TransitionRestore_TransitionRestorePre(int pThis, DHookReturn hReturn)
{
	if (IsFakeClient(pThis) || GetClientTeam(pThis) > 2)
	{
		return MRES_Ignored;
	}

	Address pData = TransitionRestore_FindPlayerDataByUserId(GetClientUserId(pThis));
	if (!pData)
	{
		return MRES_Ignored;
	}

	char value[4];
	SDKCall(g_TransitionRestore_hKVGetString, pData, value, sizeof(value), "teamNumber", "0");
	if (StringToInt(value) != 2)
	{
		return MRES_Ignored;
	}

	char error[160];
	if (!MP_Patch_Apply(g_TransitionRestore_iPatchByUserId, error, sizeof(error)))
	{
		MP_LogOncePerMap("transition_restore", "apply", "%s", error);
	}
	return MRES_Ignored;
}

static MRESReturn TransitionRestore_TransitionRestorePost(int pThis, DHookReturn hReturn)
{
	MP_Patch_Revert(g_TransitionRestore_iPatchByUserId);
	return MRES_Ignored;
}

// Level restart (team wiped): hand each survivor the saved data that matches its
// current model and character, instead of whatever the game picks.
static MRESReturn TransitionRestore_SaveDataRestorePre(Address pThis, DHookParam hParams)
{
	if (!g_TransitionRestore_bOnRestart)
	{
		return MRES_Ignored;
	}

	int player = hParams.Get(1);
	if (GetClientTeam(player) > 2)
	{
		return MRES_Ignored;
	}

	Address pData;
	char ModelName[128];
	int m_survivorCharacter = GetEntProp(player, Prop_Send, "m_survivorCharacter");
	if (IsFakeClient(player) || !TransitionRestore_FindPlayerDataByUserId(GetClientUserId(player)))
	{
		GetClientModel(player, ModelName, sizeof(ModelName));
		pData = TransitionRestore_FindBotDataByModelName(ModelName);
		if (pData)
		{
			g_TransitionRestore_pThis = pThis;
			g_TransitionRestore_pData = LoadFromAddress(pThis, NumberType_Int32);
			StoreToAddress(pThis, pData, NumberType_Int32);
		}
	}

	if (!pData)
	{
		pData = LoadFromAddress(pThis, NumberType_Int32);
		char value[4];
		SDKCall(g_TransitionRestore_hKVGetString, pData, value, sizeof(value), "teamNumber", "0");
		if (StringToInt(value) != 2)
		{
			return MRES_Ignored;
		}
	}

	char character[4];
	SDKCall(g_TransitionRestore_hKVGetString, pData, ModelName, sizeof(ModelName), "ModelName", "");
	SDKCall(g_TransitionRestore_hKVGetString, pData, character, sizeof(character), "character", "0");
	strcopy(g_TransitionRestore_sSavedModel, sizeof(g_TransitionRestore_sSavedModel), ModelName);
	strcopy(g_TransitionRestore_sSavedCharacter, sizeof(g_TransitionRestore_sSavedCharacter), character);

	GetClientModel(player, ModelName, sizeof(ModelName));
	SDKCall(g_TransitionRestore_hKVSetString, pData, "ModelName", ModelName);
	IntToString(m_survivorCharacter, character, sizeof(character));
	SDKCall(g_TransitionRestore_hKVSetString, pData, "character", character);
	return MRES_Ignored;
}

static MRESReturn TransitionRestore_SaveDataRestorePost(Address pThis, DHookParam hParams)
{
	if (!g_TransitionRestore_bOnRestart)
	{
		return MRES_Ignored;
	}

	if (g_TransitionRestore_sSavedCharacter[0])
	{
		Address pData = LoadFromAddress(pThis, NumberType_Int32);
		if (pData)
		{
			SDKCall(g_TransitionRestore_hKVSetString, pData, "ModelName", g_TransitionRestore_sSavedModel);
			SDKCall(g_TransitionRestore_hKVSetString, pData, "character", g_TransitionRestore_sSavedCharacter);
		}
		g_TransitionRestore_sSavedModel[0] = '\0';
		g_TransitionRestore_sSavedCharacter[0] = '\0';
	}

	if (g_TransitionRestore_pThis)
	{
		StoreToAddress(g_TransitionRestore_pThis, g_TransitionRestore_pData, NumberType_Int32);
	}
	g_TransitionRestore_pThis = Address_Null;
	g_TransitionRestore_pData = Address_Null;
	return MRES_Ignored;
}

// Players joining during a transition must not take over the bot of a player who
// is still loading.
static MRESReturn TransitionRestore_IsHumanSpectatorValidPre(Address pThis, DHookReturn hReturn, DHookParam hParams)
{
	if (!GetClientOfUserId(GetEntProp(hParams.Get(1), Prop_Send, "m_humanSpectatorUserID")))
	{
		return MRES_Ignored;
	}
	hReturn.Value = 1;
	return MRES_Supercede;
}

// Don't fill survivor slots with new bots before RestoreTransitionedSurvivorBots
// has restored the saved ones.
static MRESReturn TransitionRestore_FillSlotsPre(Address pThis, DHookReturn hReturn)
{
	Address director = L4D_GetPointer(POINTER_DIRECTOR);
	if (!director || !SDKCall(g_TransitionRestore_hIsInTransition, director))
	{
		return MRES_Ignored;
	}
	if (!LoadFromAddress(g_TransitionRestore_pSavedSurvivorBotsCount, NumberType_Int32))
	{
		return MRES_Ignored;
	}
	hReturn.Value = 0;
	return MRES_Supercede;
}

// The saved data of a human player, by the UserId it was saved under.
static Address TransitionRestore_FindPlayerDataByUserId(int userid)
{
	int count = LoadFromAddress(g_TransitionRestore_pSavedPlayersCount, NumberType_Int32);
	if (!count)
	{
		return Address_Null;
	}

	Address kv = view_as<Address>(LoadFromAddress(g_TransitionRestore_pSavedPlayersCount + view_as<Address>(4), NumberType_Int32));
	if (!kv)
	{
		return Address_Null;
	}

	Address ptr;
	char value[12];
	for (int i = 0; i < count; i++)
	{
		ptr = view_as<Address>(LoadFromAddress(kv + view_as<Address>(4 * i), NumberType_Int32));
		if (!ptr)
		{
			continue;
		}
		SDKCall(g_TransitionRestore_hKVGetString, ptr, value, sizeof(value), "userID", "0");
		if (StringToInt(value) == userid)
		{
			return ptr;
		}
	}
	return Address_Null;
}

// Preference: unused with the same model > unused, other model > used, same model
// > used, other model.
static Address TransitionRestore_FindBotDataByModelName(const char[] model)
{
	int count = LoadFromAddress(g_TransitionRestore_pSavedLevelRestartSurvivorBotsCount, NumberType_Int32);
	if (!count)
	{
		return Address_Null;
	}

	Address kv = view_as<Address>(LoadFromAddress(g_TransitionRestore_pSavedLevelRestartSurvivorBotsCount + view_as<Address>(4), NumberType_Int32));
	if (!kv)
	{
		return Address_Null;
	}

	Address ptr;
	char value[128];
	ArrayList candidates = new ArrayList(2);
	for (int i = 0; i < count; i++)
	{
		ptr = view_as<Address>(LoadFromAddress(kv + view_as<Address>(4 * i), NumberType_Int32));
		if (!ptr)
		{
			continue;
		}

		SDKCall(g_TransitionRestore_hKVGetString, ptr, value, sizeof(value), "teamNumber", "0");
		if (StringToInt(value) != 2)
		{
			continue;
		}

		SDKCall(g_TransitionRestore_hKVGetString, ptr, value, sizeof(value), "ModelName", "");
		bool sameModel = strcmp(value, model, false) == 0;
		int rank = g_TransitionRestore_aBotData.FindValue(ptr) == -1 ? (sameModel ? 0 : 1) : (sameModel ? 2 : 3);
		candidates.Set(candidates.Push(rank), ptr, 1);
	}

	if (!candidates.Length)
	{
		ptr = Address_Null;
	}
	else
	{
		candidates.Sort(Sort_Ascending, Sort_Integer);
		ptr = candidates.Get(0, 1);
		if (candidates.Get(0, 0) < 2)
		{
			g_TransitionRestore_aBotData.Push(ptr);
		}
	}
	delete candidates;
	return ptr;
}
