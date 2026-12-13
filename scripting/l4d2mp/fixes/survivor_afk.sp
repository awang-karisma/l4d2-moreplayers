/*
 * Module survivor_afk: with 5+ survivors, a player going idle is attached to the
 * wrong (or an occupied) bot. Attach them to the bot created for them instead.
 *
 * Upstream: [L4D2]Survivor_AFK_Fix 1.0.4 by Lux (LuxLuma)
 *           https://forums.alliedmods.net/showthread.php?t=326742
 *           https://github.com/LuxLuma/Left-4-fix/tree/master/left%204%20fix/survivors/survivor_afk_fix
 * License:  GPL-3.0-or-later. Copyright (C) 2020 LuxLuma <acceliacat@gmail.com>
 *
 * Changes from upstream:
 *   - The SetHumanSpectator SDKCall uses Left4DHooks' L4D_SetHumanSpec. This
 *     module still detours SurvivorBot::SetHumanSpectator itself, so that
 *     signature stays in our gamedata.
 *   - The DEBUG-only sm_afktest command is not ported.
 *   - OnGoAFKPre returns MRES_Ignored explicitly (upstream fell off the end).
 *   - L4D1 gamedata removed; functions and globals prefixed SurvivorAfk_.
 */

static DynamicDetour g_SurvivorAfk_hGoAFK;
static DynamicDetour g_SurvivorAfk_hSetHumanSpec;
static Handle g_SurvivorAfk_hSetObserverTarget;

static bool g_SurvivorAfk_bShouldFixAFK;
static int g_SurvivorAfk_iSurvivorBot;
static bool g_SurvivorAfk_bShouldIgnore;

bool SurvivorAfk_Setup(GameData gd, char[] error, int maxlen)
{
	if (!MP_Detour_Setup(gd, "l4d2mp::CTerrorPlayer::GoAwayFromKeyboard", g_SurvivorAfk_hGoAFK, error, maxlen)
		|| !MP_Detour_Setup(gd, "l4d2mp::SurvivorBot::SetHumanSpectator", g_SurvivorAfk_hSetHumanSpec, error, maxlen))
	{
		return false;
	}

	if (!MP_GD_StartSDKCall(gd, SDKCall_Player, SDKConf_Virtual, "CTerrorPlayer::SetObserverTarget", error, maxlen))
	{
		return false;
	}
	PrepSDKCall_AddParameter(SDKType_CBaseEntity, SDKPass_Pointer);
	g_SurvivorAfk_hSetObserverTarget = EndPrepSDKCall();
	if (g_SurvivorAfk_hSetObserverTarget == null)
	{
		strcopy(error, maxlen, "could not prepare SDKCall CTerrorPlayer::SetObserverTarget");
		return false;
	}
	return true;
}

bool SurvivorAfk_Enable(char[] error, int maxlen)
{
	return MP_Detour_Enable(g_SurvivorAfk_hGoAFK, Hook_Pre, SurvivorAfk_OnGoAFKPre, error, maxlen)
		&& MP_Detour_Enable(g_SurvivorAfk_hGoAFK, Hook_Post, SurvivorAfk_OnGoAFKPost, error, maxlen)
		&& MP_Detour_Enable(g_SurvivorAfk_hSetHumanSpec, Hook_Pre, SurvivorAfk_OnSetHumanSpectatorPre, error, maxlen);
}

static MRESReturn SurvivorAfk_OnGoAFKPre(int pThis)
{
	if (g_SurvivorAfk_bShouldFixAFK)
	{
		MP_LogError("survivor_afk", "CTerrorPlayer::GoAwayFromKeyboard re-entered before the previous call finished");
	}

	g_SurvivorAfk_bShouldFixAFK = true;
	return MRES_Ignored;
}

// The game is single threaded: the survivor_bot created while GoAwayFromKeyboard
// runs is the one made for this player.
void SurvivorAfk_OnEntityCreated(int entity, const char[] classname)
{
	if (!g_SurvivorAfk_bShouldFixAFK)
	{
		return;
	}

	if (classname[0] != 's' || !StrEqual(classname, "survivor_bot", false))
	{
		return;
	}

	g_SurvivorAfk_iSurvivorBot = entity;
}

static MRESReturn SurvivorAfk_OnSetHumanSpectatorPre(int pThis, DHookParam hParams)
{
	if (g_SurvivorAfk_bShouldIgnore || !g_SurvivorAfk_bShouldFixAFK || g_SurvivorAfk_iSurvivorBot < 1)
	{
		return MRES_Ignored;
	}

	return MRES_Supercede;
}

// pThis is always a real player's CTerrorPlayer here.
static MRESReturn SurvivorAfk_OnGoAFKPost(int pThis)
{
	if (g_SurvivorAfk_bShouldFixAFK && g_SurvivorAfk_iSurvivorBot > 0 && IsFakeClient(g_SurvivorAfk_iSurvivorBot))
	{
		g_SurvivorAfk_bShouldIgnore = true;

		L4D_SetHumanSpec(g_SurvivorAfk_iSurvivorBot, pThis);
		SDKCall(g_SurvivorAfk_hSetObserverTarget, pThis, g_SurvivorAfk_iSurvivorBot);

		SurvivorAfk_WriteTakeoverPanel(pThis, g_SurvivorAfk_iSurvivorBot);

		g_SurvivorAfk_bShouldIgnore = false;
	}

	g_SurvivorAfk_iSurvivorBot = 0;
	g_SurvivorAfk_bShouldFixAFK = false;
	return MRES_Ignored;
}

// For the rare case where the takeover panel doesn't show (upstream credits
// Leonardo for the VGUI key/value layout).
static void SurvivorAfk_WriteTakeoverPanel(int client, int bot)
{
	char buf[4];
	int character = GetEntProp(bot, Prop_Send, "m_survivorCharacter", 1);
	IntToString(character, buf, sizeof(buf));

	BfWrite msg = view_as<BfWrite>(StartMessageOne("VGUIMenu", client));
	msg.WriteString("takeover_survivor_bar"); // type
	msg.WriteByte(true);                      // show
	msg.WriteByte(1);                         // number of keys
	msg.WriteString("character");
	msg.WriteString(buf);
	EndMessage();
}
