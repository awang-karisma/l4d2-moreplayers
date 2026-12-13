/*
 * Module survivor_identity: with 5+ survivors, a survivor's character and model
 * change when a player connects or disconnects. Keep each survivor's model when
 * bots and players replace each other.
 *
 * Upstream: [L4D1/2] Survivor Identity Fix for 5+ Survivors 1.7b by Merudo, Shadowysn
 *           https://forums.alliedmods.net/showpost.php?p=2718792&postcount=36
 *           (original thread https://forums.alliedmods.net/showthread.php?p=2403731#post2403731)
 * License:  not stated in the source; published as a SourceMod plugin (GPLv3 terms).
 *           To be confirmed with the authors before 1.0 (see CREDITS.md).
 *
 * Changes from upstream:
 *   - The detour comes from our gamedata ("l4d2mp::CBasePlayer::SetModel") instead
 *     of a gamedata file the plugin generated at runtime.
 *   - L4D1 and Windows signatures removed; functions and globals prefixed
 *     SurvivorIdentity_.
 */

#define SURVIVORIDENTITY_TEAM_SURVIVOR 2
#define SURVIVORIDENTITY_TEAM_PASSING  4

static DynamicDetour g_SurvivorIdentity_hSetModel;
static char g_SurvivorIdentity_sModels[MAXPLAYERS + 1][128];

static const char g_SurvivorIdentity_sNames[8][] = { "Nick", "Rochelle", "Coach", "Ellis", "Bill", "Zoey", "Francis", "Louis" };
static const char g_SurvivorIdentity_sModelPaths[8][] =
{
	"models/survivors/survivor_gambler.mdl",
	"models/survivors/survivor_producer.mdl",
	"models/survivors/survivor_coach.mdl",
	"models/survivors/survivor_mechanic.mdl",
	"models/survivors/survivor_namvet.mdl",
	"models/survivors/survivor_teenangst.mdl",
	"models/survivors/survivor_biker.mdl",
	"models/survivors/survivor_manager.mdl"
};

bool SurvivorIdentity_Setup(GameData gd, char[] error, int maxlen)
{
	return MP_Detour_Setup(gd, "l4d2mp::CBasePlayer::SetModel", g_SurvivorIdentity_hSetModel, error, maxlen);
}

bool SurvivorIdentity_Enable(char[] error, int maxlen)
{
	// Upstream keeps an empty pre hook because the post hook alone crashed with
	// older DHooks; harmless with SourceMod 1.12, kept for parity.
	if (!MP_Detour_Enable(g_SurvivorIdentity_hSetModel, Hook_Pre, SurvivorIdentity_SetModel_Pre, error, maxlen)
		|| !MP_Detour_Enable(g_SurvivorIdentity_hSetModel, Hook_Post, SurvivorIdentity_SetModel, error, maxlen))
	{
		return false;
	}

	HookEvent("player_bot_replace", SurvivorIdentity_Event_PlayerToBot, EventHookMode_Post);
	HookEvent("bot_player_replace", SurvivorIdentity_Event_BotToPlayer, EventHookMode_Post);
	return true;
}

static MRESReturn SurvivorIdentity_SetModel_Pre(int client, DHookParam hParams)
{
	return MRES_Ignored;
}

// Remembers each survivor's model whenever it's set: when player_bot_replace
// fires the player's model is already a hunter's.
static MRESReturn SurvivorIdentity_SetModel(int client, DHookParam hParams)
{
	if (client < 1 || client > MaxClients || !IsClientInGame(client))
	{
		return MRES_Ignored;
	}

	if (!SurvivorIdentity_IsSurvivor(client))
	{
		g_SurvivorIdentity_sModels[client][0] = '\0';
		return MRES_Ignored;
	}

	char model[128];
	hParams.GetString(1, model, sizeof(model));
	if (StrContains(model, "survivors", false) >= 0)
	{
		strcopy(g_SurvivorIdentity_sModels[client], sizeof(g_SurvivorIdentity_sModels[]), model);
	}
	return MRES_Ignored;
}

// Bot replaced by player
static void SurvivorIdentity_Event_BotToPlayer(Event event, const char[] name, bool dontBroadcast)
{
	int player = GetClientOfUserId(event.GetInt("player"));
	int bot    = GetClientOfUserId(event.GetInt("bot"));

	if (player == 0 || bot == 0 || !SurvivorIdentity_IsSurvivor(player) || IsFakeClient(player))
	{
		return; // ignore fake players (a side product of creating bots)
	}

	char model[128];
	GetClientModel(bot, model, sizeof(model));
	SetEntityModel(player, model);
	SetEntProp(player, Prop_Send, "m_survivorCharacter", GetEntProp(bot, Prop_Send, "m_survivorCharacter"));
}

// Player replaced by bot
static void SurvivorIdentity_Event_PlayerToBot(Event event, const char[] name, bool dontBroadcast)
{
	int player = GetClientOfUserId(event.GetInt("player"));
	int bot    = GetClientOfUserId(event.GetInt("bot"));

	if (player == 0 || bot == 0 || !SurvivorIdentity_IsSurvivor(player) || IsFakeClient(player))
	{
		return;
	}

	if (g_SurvivorIdentity_sModels[player][0] != '\0')
	{
		SetEntProp(bot, Prop_Send, "m_survivorCharacter", GetEntProp(player, Prop_Send, "m_survivorCharacter"));
		SetEntityModel(bot, g_SurvivorIdentity_sModels[player]); // the player's model is a hunter's at this point
		for (int i = 0; i < sizeof(g_SurvivorIdentity_sModelPaths); i++)
		{
			if (strcmp(g_SurvivorIdentity_sModels[player], g_SurvivorIdentity_sModelPaths[i], false) == 0)
			{
				SetClientInfo(bot, "name", g_SurvivorIdentity_sNames[i]);
				break;
			}
		}
	}
}

static bool SurvivorIdentity_IsSurvivor(int client)
{
	int team = GetClientTeam(client);
	return team == SURVIVORIDENTITY_TEAM_SURVIVOR || team == SURVIVORIDENTITY_TEAM_PASSING;
}
