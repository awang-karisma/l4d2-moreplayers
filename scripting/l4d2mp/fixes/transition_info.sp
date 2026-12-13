/*
 * Module transition_info: after a map change that wasn't a campaign transition
 * (vote, admin changelevel), the director keeps the previous transition info and
 * the next map starts with wrong survivor data. Clear it the way a server shutdown
 * does. Needs module changelevel (as upstream's README requires l4d2_fix_changelevel).
 *
 * Upstream: Transition Info Fix (l4d2_transition_info_fix) 1.0.2-2024/12/30 by IA/NanaNana
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_transition_info_fix
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Changes from upstream:
 *   - The CDirector address comes from Left4DHooks (L4D_GetPointer(POINTER_DIRECTOR)),
 *     so TheDirector / DirectorMusicBanks_OnRoundStart aren't in our gamedata.
 *   - Functions and globals prefixed TransitionInfo_.
 */

static DynamicDetour g_TransitionInfo_hChangeLevelNow;
static Handle g_TransitionInfo_hServerShutdown;
static bool g_TransitionInfo_bTransition;
static bool g_TransitionInfo_bIsVersus;

bool TransitionInfo_Setup(GameData gd, char[] error, int maxlen)
{
	if (!MP_Detour_Setup(gd, "l4d2mp::InfoChangelevel::ChangeLevelNow", g_TransitionInfo_hChangeLevelNow, error, maxlen))
	{
		return false;
	}

	if (!MP_GD_StartSDKCall(gd, SDKCall_Raw, SDKConf_Signature, "CDirector::OnServerShutdown", error, maxlen))
	{
		return false;
	}
	g_TransitionInfo_hServerShutdown = EndPrepSDKCall();
	if (g_TransitionInfo_hServerShutdown == null)
	{
		strcopy(error, maxlen, "could not create the CDirector::OnServerShutdown SDKCall");
		return false;
	}
	return true;
}

bool TransitionInfo_Enable(char[] error, int maxlen)
{
	HookEntityOutput("info_gamemode", "OnCoop", TransitionInfo_OnGameMode);
	HookEntityOutput("info_gamemode", "OnVersus", TransitionInfo_OnGameMode);
	HookEntityOutput("info_gamemode", "OnSurvival", TransitionInfo_OnGameMode);
	HookEntityOutput("info_gamemode", "OnScavenge", TransitionInfo_OnGameMode);
	return MP_Detour_Enable(g_TransitionInfo_hChangeLevelNow, Hook_Post, TransitionInfo_ChangeLevelNowPost, error, maxlen);
}

static void TransitionInfo_OnGameMode(const char[] output, int caller, int activator, float delay)
{
	g_TransitionInfo_bIsVersus = strcmp(output[2], "Versus") == 0;
}

// info_changelevel fired: this map change is a campaign transition.
static MRESReturn TransitionInfo_ChangeLevelNowPost(Address pThis)
{
	g_TransitionInfo_bTransition = true;
	return MRES_Ignored;
}

void TransitionInfo_OnMapEnd()
{
	if (!g_TransitionInfo_bTransition && !g_TransitionInfo_bIsVersus)
	{
		Address director = L4D_GetPointer(POINTER_DIRECTOR);
		if (director)
		{
			SDKCall(g_TransitionInfo_hServerShutdown, director);
		}
	}
	g_TransitionInfo_bTransition = false;
}
