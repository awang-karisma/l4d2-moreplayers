/*
 * slots/botcreate.sp: spawn a survivor bot without the director's survivor limit.
 *
 * Upstream: [L4D1 & L4D2] CreateSurvivorBot (l4d_CreateSurvivorBot) 1.0h
 *           by MicroLeo (port by Dragokas), Harry
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_CreateSurvivorBot
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Changes from upstream:
 *   - Internal function MP_CreateSurvivorBot() instead of the CreateSurvivorBot native.
 *   - CTerrorPlayer::RoundRespawn is called through Left4DHooks' L4D_RespawnPlayer
 *     instead of our own signature.
 *   - Linux symbol used directly as a signature (no Windows call-site XRef, no "OS" offset).
 *
 * Left4DHooks' L4D2Direct_AddSurvivorBot can't replace this: it returns no client
 * index, and the slots module has to know which bot it created.
 */

static Handle g_Slots_hNextBotCreatePlayerBot;

bool Slots_BotCreate_Setup(GameData gd, char[] error, int maxlen)
{
	if (!MP_GD_StartSDKCall(gd, SDKCall_Static, SDKConf_Signature, "NextBotCreatePlayerBot<SurvivorBot>", error, maxlen))
	{
		return false;
	}
	PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
	PrepSDKCall_SetReturnInfo(SDKType_CBasePlayer, SDKPass_Pointer);
	g_Slots_hNextBotCreatePlayerBot = EndPrepSDKCall();
	if (g_Slots_hNextBotCreatePlayerBot == null)
	{
		strcopy(error, maxlen, "could not prepare SDKCall NextBotCreatePlayerBot<SurvivorBot>");
		return false;
	}
	return true;
}

// Returns the new bot's client index, or -1 if no slot is free or creation failed.
int MP_CreateSurvivorBot()
{
	if (GetClientCount(false) >= MaxClients)
	{
		return -1;
	}

	int bot = SDKCall(g_Slots_hNextBotCreatePlayerBot, "I am Bot");
	if (bot > 0 && IsValidEntity(bot))
	{
		ChangeClientTeam(bot, SLOTS_TEAM_SURVIVORS);

		if (!IsPlayerAlive(bot))
		{
			L4D_RespawnPlayer(bot);
		}
		return bot;
	}

	return -1;
}
