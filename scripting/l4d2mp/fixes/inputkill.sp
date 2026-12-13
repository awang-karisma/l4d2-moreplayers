/*
 * Module inputkill: map logic that fires the Kill input on a player entity kicks
 * that client. Override the survivor's VScript InputKill hook to refuse it.
 *
 * Upstream: [L4D2] InputKill Kick Prevention 1.0 by Shadowysn
 *           https://forums.alliedmods.net/showthread.php?t=332860
 * License:  not stated in the source; published as a SourceMod plugin (GPLv3 terms).
 *
 * Changes from upstream:
 *   - The OnPluginStart loop over connected clients isn't ported: the plugin is
 *     loaded at server start, before anyone connects.
 *   - The OnPluginEnd reset (plugin_shouldKill <- true) is kept, through
 *     Modules_OnPluginEnd, so unloading doesn't leave players immune to Kill.
 *   - Version cvar and engine check removed; functions prefixed InputKill_.
 *   - KillHierarchy still can't be stopped (same as upstream).
 */

#define INPUTKILL_TEAM_PASSING 4

bool InputKill_Setup(GameData gd, char[] error, int maxlen)
{
	#pragma unused gd
	#pragma unused error
	#pragma unused maxlen
	return true;
}

bool InputKill_Enable(char[] error, int maxlen)
{
	#pragma unused error
	#pragma unused maxlen
	return true; // works through InputKill_OnEntityCreated
}

void InputKill_OnEntityCreated(int entity, const char[] classname)
{
	if ((classname[0] == 's' || classname[0] == 'p')
		&& (StrEqual(classname, "survivor_bot", false) || StrEqual(classname, "player", false)))
	{
		SDKHook(entity, SDKHook_SpawnPost, InputKill_SpawnPost);
	}
}

void InputKill_OnPluginEnd()
{
	if (!IsValidEntity(0))
	{
		return;
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		InputKill_PreventKill(i, false);
	}
}

static void InputKill_SpawnPost(int client)
{
	if (client <= 0 || !IsValidEntity(client))
	{
		return;
	}
	InputKill_PreventKill(client, true);
	SDKUnhook(client, SDKHook_SpawnPost, InputKill_SpawnPost);
}

static void InputKill_PreventKill(int client, bool toggle)
{
	if (!InputKill_IsValidClient(client) || (GetClientTeam(client) == INPUTKILL_TEAM_PASSING && IsFakeClient(client)))
	{
		return;
	}

	// The player idle on this bot gets the same protection.
	if (HasEntProp(client, Prop_Send, "m_humanSpectatorUserID"))
	{
		int idle = GetClientOfUserId(GetEntProp(client, Prop_Send, "m_humanSpectatorUserID"));
		if (InputKill_IsValidClient(idle))
		{
			InputKill_PreventKill(idle, toggle);
		}
	}

	SetVariantString("self.ValidateScriptScope()");
	AcceptEntityInput(client, "RunScriptCode");

	if (toggle)
	{
		SetVariantString("plugin_shouldKill <- false;");
		AcceptEntityInput(client, "RunScriptCode");
		SetVariantString("function InputKill() {return plugin_shouldKill}");
	}
	else
	{
		SetVariantString("plugin_shouldKill <- true;");
	}
	AcceptEntityInput(client, "RunScriptCode");
}

static bool InputKill_IsValidClient(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client)
		&& !IsClientSourceTV(client) && !IsClientReplay(client);
}
