/*
 * Module changelevel: a map change that isn't a campaign transition (admin
 * changelevel, vote, sm_map) leaves the director's transition state behind: scores,
 * mission time, the landmark of the last transition. Survivors then spawn dead or
 * outside the saferoom. Reset that state the way a new campaign does. Also resolve
 * partial map names ("c4m1") to full names before the engine sees them.
 *
 * Upstream: [L4D2] Fix Changelevel 1.3 by Lux (for "l4d2_changelevel"), Forgetest
 *           https://github.com/Target5150/MoYu_Server_Stupid_Plugins/tree/master/The%20Last%20Stand/l4d2_fix_changelevel
 * License:  GPL-3.0 (Target5150/MoYu_Server_Stupid_Plugins)
 *
 * Changes from upstream:
 *   - GameDataWrapper (SetFailState on any missing key) replaced by core/gamedata.sp
 *     helpers: a missing key makes this module unavailable.
 *   - The CDirector methodmap is a set of Changelevel_ functions; TheDirector is
 *     read from Left4DHooks when the detour runs instead of once at load.
 *   - The landmark and string writes are plain data writes (not code), as upstream.
 */

static Handle g_Changelevel_hClearTeamScores;
static Handle g_Changelevel_hOnBeginTransition;
static Handle g_Changelevel_hOnBeginChangeLevel;
static DynamicDetour g_Changelevel_hChangeLevel;

static int g_Changelevel_iOffs_m_mapDurationTimer;
static int g_Changelevel_iOffs_m_flTotalMissionElaspedTime;
static int g_Changelevel_iOffs_m_szOriginalMap;
static Address g_Changelevel_p_m_isTransitioning;
static Address g_Changelevel_p_s_landmarkName;
static Address g_Changelevel_p_s_landmarkPosition;

bool Changelevel_Setup(GameData gd, char[] error, int maxlen)
{
	if (!MP_GD_GetOffset(gd, "CDirector::m_mapDurationTimer", g_Changelevel_iOffs_m_mapDurationTimer, error, maxlen)
		|| !MP_GD_GetOffset(gd, "CDirector::m_flTotalMissionElaspedTime", g_Changelevel_iOffs_m_flTotalMissionElaspedTime, error, maxlen)
		|| !MP_GD_GetOffset(gd, "CDirector::m_szOriginalMap", g_Changelevel_iOffs_m_szOriginalMap, error, maxlen)
		|| !MP_GD_GetAddress(gd, "CDirector::m_isTransitioning", g_Changelevel_p_m_isTransitioning, error, maxlen)
		|| !MP_GD_GetAddress(gd, "s_landmarkName", g_Changelevel_p_s_landmarkName, error, maxlen)
		|| !MP_GD_GetAddress(gd, "s_landmarkPosition", g_Changelevel_p_s_landmarkPosition, error, maxlen))
	{
		return false;
	}

	if (!MP_GD_StartSDKCall(gd, SDKCall_Raw, SDKConf_Signature, "CDirector::ClearTeamScores", error, maxlen))
	{
		return false;
	}
	PrepSDKCall_AddParameter(SDKType_Bool, SDKPass_Plain);
	g_Changelevel_hClearTeamScores = EndPrepSDKCall();

	if (!MP_GD_StartSDKCall(gd, SDKCall_Raw, SDKConf_Signature, "CDirector::OnBeginTransition", error, maxlen))
	{
		return false;
	}
	PrepSDKCall_AddParameter(SDKType_Bool, SDKPass_Plain);
	g_Changelevel_hOnBeginTransition = EndPrepSDKCall();

	if (!MP_GD_StartSDKCall(gd, SDKCall_GameRules, SDKConf_Signature, "CTerrorGameRules::OnBeginChangeLevel", error, maxlen))
	{
		return false;
	}
	PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
	g_Changelevel_hOnBeginChangeLevel = EndPrepSDKCall();

	if (g_Changelevel_hClearTeamScores == null || g_Changelevel_hOnBeginTransition == null || g_Changelevel_hOnBeginChangeLevel == null)
	{
		strcopy(error, maxlen, "could not create the CDirector/CTerrorGameRules SDKCalls");
		return false;
	}

	return MP_Detour_Setup(gd, "l4d2mp::CVEngineServer::ChangeLevel", g_Changelevel_hChangeLevel, error, maxlen);
}

bool Changelevel_Enable(char[] error, int maxlen)
{
	return MP_Detour_Enable(g_Changelevel_hChangeLevel, Hook_Pre, Changelevel_ChangeLevelPre, error, maxlen);
}

static MRESReturn Changelevel_ChangeLevelPre(DHookParam hParams)
{
	Address director = L4D_GetPointer(POINTER_DIRECTOR);
	if (!director)
	{
		return MRES_Ignored;
	}

	char map[64];
	hParams.GetString(1, map, sizeof(map));

	// sm_map and others accept partial names like "c4m1" for "c4m1_milltown_a" but
	// pass the partial name to the engine, which then can't load it.
	bool changedParam = false;
	char fullMap[64];
	if (GetMapDisplayName(map, fullMap, sizeof(fullMap)))
	{
		strcopy(map, sizeof(map), fullMap);
		hParams.SetString(1, fullMap);
		changedParam = true;
	}

	// A real campaign transition: the game handles it.
	if (LoadFromAddress(g_Changelevel_p_m_isTransitioning, NumberType_Int8))
	{
		return changedParam ? MRES_ChangedHandled : MRES_Ignored;
	}

	SDKCall(g_Changelevel_hClearTeamScores, director, true);
	ITimer_Start(view_as<IntervalTimer>(director + view_as<Address>(g_Changelevel_iOffs_m_mapDurationTimer)));
	StoreToAddress(director + view_as<Address>(g_Changelevel_iOffs_m_flTotalMissionElaspedTime), 0.0, NumberType_Int32);
	Changelevel_StoreString(director + view_as<Address>(g_Changelevel_iOffs_m_szOriginalMap), map, 32);
	Changelevel_ClearTransitionedLandmarkName();
	SDKCall(g_Changelevel_hOnBeginTransition, director, false);
	SDKCall(g_Changelevel_hOnBeginChangeLevel, map);

	return changedParam ? MRES_ChangedHandled : MRES_Ignored;
}

static void Changelevel_ClearTransitionedLandmarkName()
{
	StoreToAddress(g_Changelevel_p_s_landmarkName, 0, NumberType_Int8);
	StoreToAddress(g_Changelevel_p_s_landmarkPosition, 0.0, NumberType_Int32);
	StoreToAddress(g_Changelevel_p_s_landmarkPosition + view_as<Address>(4), 0.0, NumberType_Int32);
	StoreToAddress(g_Changelevel_p_s_landmarkPosition + view_as<Address>(8), 0.0, NumberType_Int32);
}

static void Changelevel_StoreString(Address dest, const char[] src, int maxlength)
{
	int len = strlen(src);
	if (len > maxlength - 1)
	{
		len = maxlength - 1;
	}
	for (int i = 0; i < len; ++i)
	{
		StoreToAddress(dest + view_as<Address>(i), src[i], NumberType_Int8);
	}
	StoreToAddress(dest + view_as<Address>(len), 0, NumberType_Int8);
}
