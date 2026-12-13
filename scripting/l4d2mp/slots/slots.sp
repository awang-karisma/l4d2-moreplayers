/*
 * Module slots: more than four survivors. When a 5th+ player joins and no bot is
 * free to take over, spawn a survivor bot for them; keep at least
 * l4d2mp_min_survivors survivors at round start; let spectators !join; give
 * mid-round survivors health and a loadout; add first-aid kits for survivors beyond
 * four; remove surplus bots when players leave.
 *
 * Upstream: [L4D(2)] MultiSlots Improved (l4dmultislots) 7.4 (2026-04-16)
 *           by SwiftReal, MI 5, ururu, KhMaIBQ, HarryPotter
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4dmultislots
 *           plus l4d_CreateSurvivorBot 1.0h (slots/botcreate.sp)
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Files:
 *   slots.sp       setup/enable, settings, map and client forwards
 *   botcreate.sp   MP_CreateSurvivorBot (NextBotCreatePlayerBot<SurvivorBot>)
 *   join.sp        joining: auto-join, !join, takeover, mid-round spawn, sm_l4d2mp_addbot
 *   roundstart.sp  round flow: start/end, extra kits, spawn invincibility, finale, transitions
 *   cleanup.sp     surplus bot removal and survivor counting helpers
 *
 * Settings (frozen at server start):
 *   l4d2mp_survivor_limit      <- l4d_multislots_max_survivors (upstream default 10)
 *   l4d2mp_min_survivors       <- l4d_multislots_min_survivors; also sets the game's survivor_limit
 *   l4d2mp_extra_kits          <- _saferoom_extra_first_aid and _finale_extra_first_aid
 *   l4d2mp_spawn_loadout       <- _firstweapon .. _fifthweapon (numeric tables replaced by give names)
 *   l4d2mp_spawn_health        <- _respawnhp
 *   l4d2mp_spawn_temp_health   <- _respawnbuffhp
 *   l4d2mp_spawn_invincible    <- _respawn_invincibletime
 *   l4d2mp_join_command        <- _join_command_block (inverted)
 *   l4d2mp_bot_items_drop      <- _bot_items_delete (inverted: 1 drops items, 0 deletes them)
 *
 * Hard-coded upstream values:
 *   spawn_survivors_roundstart 1   (l4d2mp_min_survivors means "present at round start")
 *   spec_message_interval      25 s
 *   steamid_validate           1   (Steam ID must be authenticated before joining)
 *   alive_bot_time 0, no_second_free_spawn 0: a joining player always gets a live
 *   survivor. With these values upstream's dead-bot paths are unreachable, so they
 *   aren't ported: dead_bot_method, free_spawn_crash_player, the Steam ID record of
 *   who already spawned, and the countdown timer.
 *
 * Other changes from upstream:
 *   - Versus/scavenge (player-controlled infected) is out of scope for 1.x: no team
 *     balance, no auto-join, and !join only answers that it's co-op only.
 *   - sm_muladdbot is sm_l4d2mp_addbot (ADMFLAG_CHEATS) and also works from the
 *     server console (the smoke test uses RCON).
 *   - The L4DMultiSlots_* natives and library aren't provided.
 *   - MultiColors replaced by MP_PrintToChat; messages in l4d2_moreplayers.phrases.txt.
 *   - A hard-coded kick of one specific Steam ID is not ported.
 *   - The MaxClients != 31 warnings are replaced by core/toolz.sp's slot budget.
 *   - L4D1 branches removed; functions and globals prefixed Slots_.
 */

#define SLOTS_TEAM_SPECTATORS 1
#define SLOTS_TEAM_SURVIVORS  2
#define SLOTS_TEAM_INFECTED   3

#define SLOTS_DELAY_KICK_NONEEDBOT       5.0
#define SLOTS_DELAY_KICK_NONEEDBOT_SAFE  15.0
#define SLOTS_DELAY_CHANGETEAM_NEWPLAYER 3.5
#define SLOTS_SPEC_MESSAGE_INTERVAL      25.0
#define SLOTS_ENTITY_SAFE_LIMIT          2000 // don't spawn items above this entity index
#define SLOTS_MAX_LOADOUT                8

// Settings, from the frozen configuration in Slots_Enable.
int g_Slots_iMaxSurvivors;
int g_Slots_iMinSurvivors;
bool g_Slots_bExtraKits;
char g_Slots_sLoadout[SLOTS_MAX_LOADOUT][64];
int g_Slots_iLoadoutCount;
int g_Slots_iRespawnHP;
int g_Slots_iRespawnBuffHP;
float g_Slots_fInvincibleTime;
bool g_Slots_bJoinCommand;
bool g_Slots_bItemsDrop;

// Game cvars read at runtime.
ConVar g_Slots_survivor_respawn_with_guns;

// Round state.
int g_Slots_iRoundStart;
int g_Slots_iPlayerSpawn;
int g_Slots_iSurvivorTransition;
int g_Slots_iBufferHP = -1;
bool g_Slots_bLeftSafeRoom;
bool g_Slots_bEnableKick;
bool g_Slots_bFinalHasStarted;
bool g_Slots_bPluginHasStarted;
float g_Slots_fSpawnGodTime[MAXPLAYERS + 1];
Handle g_Slots_hSpecCheckTimer;
Handle g_Slots_hPlayerLeftStartTimer;

// Client state.
bool g_Slots_bMaxLimitReached[MAXPLAYERS + 1];
bool g_Slots_bSteamAuthorized[MAXPLAYERS + 1];
StringMap g_Slots_smSteamIDToObserver; // players who were spectating at the last map change

static const char g_Slots_sWeaponModels[][] =
{
	"models/w_models/weapons/w_pistol_B.mdl",
	"models/w_models/weapons/w_desert_eagle.mdl",
	"models/w_models/weapons/w_rifle_m16a2.mdl",
	"models/w_models/weapons/w_rifle_ak47.mdl",
	"models/w_models/weapons/w_rifle_sg552.mdl",
	"models/w_models/weapons/w_desert_rifle.mdl",
	"models/w_models/weapons/w_autoshot_m4super.mdl",
	"models/w_models/weapons/w_shotgun_spas.mdl",
	"models/w_models/weapons/w_shotgun.mdl",
	"models/w_models/weapons/w_pumpshotgun_A.mdl",
	"models/w_models/weapons/w_smg_uzi.mdl",
	"models/w_models/weapons/w_smg_a.mdl",
	"models/w_models/weapons/w_smg_mp5.mdl",
	"models/w_models/weapons/w_sniper_mini14.mdl",
	"models/w_models/weapons/w_sniper_awp.mdl",
	"models/w_models/weapons/w_sniper_military.mdl",
	"models/w_models/weapons/w_sniper_scout.mdl",
	"models/w_models/weapons/w_m60.mdl",
	"models/w_models/weapons/w_grenade_launcher.mdl",
	"models/weapons/melee/w_chainsaw.mdl",
	"models/w_models/weapons/w_eq_molotov.mdl",
	"models/w_models/weapons/w_eq_pipebomb.mdl",
	"models/w_models/weapons/w_eq_bile_flask.mdl",
	"models/w_models/weapons/w_eq_painpills.mdl",
	"models/w_models/weapons/w_eq_adrenaline.mdl",
	"models/w_models/weapons/w_eq_Medkit.mdl",
	"models/w_models/weapons/w_eq_defibrillator.mdl",
	"models/w_models/weapons/w_eq_explosive_ammopack.mdl",
	"models/w_models/weapons/w_eq_incendiary_ammopack.mdl",
};

#include "l4d2mp/slots/botcreate.sp"
#include "l4d2mp/slots/join.sp"
#include "l4d2mp/slots/roundstart.sp"
#include "l4d2mp/slots/cleanup.sp"

bool Slots_Setup(GameData gd, char[] error, int maxlen)
{
	g_Slots_iBufferHP = FindSendPropInfo("CTerrorPlayer", "m_healthBuffer");
	if (g_Slots_iBufferHP <= 0)
	{
		strcopy(error, maxlen, "netprop CTerrorPlayer::m_healthBuffer not found");
		return false;
	}

	g_Slots_survivor_respawn_with_guns = FindConVar("survivor_respawn_with_guns");
	if (g_Slots_survivor_respawn_with_guns == null || FindConVar("survivor_limit") == null)
	{
		strcopy(error, maxlen, "cvar survivor_limit or survivor_respawn_with_guns not found");
		return false;
	}

	return Slots_BotCreate_Setup(gd, error, maxlen);
}

bool Slots_Enable(char[] error, int maxlen)
{
	#pragma unused error
	#pragma unused maxlen

	g_Slots_iMaxSurvivors = MP_Config_GetInt("l4d2mp_survivor_limit");
	g_Slots_iMinSurvivors = MP_Config_GetInt("l4d2mp_min_survivors");
	if (g_Slots_iMaxSurvivors < g_Slots_iMinSurvivors)
	{
		MP_Log("slots", "l4d2mp_survivor_limit %d is below l4d2mp_min_survivors %d; using %d", g_Slots_iMaxSurvivors, g_Slots_iMinSurvivors, g_Slots_iMinSurvivors);
		g_Slots_iMaxSurvivors = g_Slots_iMinSurvivors;
	}
	g_Slots_bExtraKits = MP_Config_GetBool("l4d2mp_extra_kits");
	g_Slots_iRespawnHP = MP_Config_GetInt("l4d2mp_spawn_health");
	g_Slots_iRespawnBuffHP = MP_Config_GetInt("l4d2mp_spawn_temp_health");
	g_Slots_fInvincibleTime = MP_Config_GetFloat("l4d2mp_spawn_invincible");
	g_Slots_bJoinCommand = MP_Config_GetBool("l4d2mp_join_command");
	g_Slots_bItemsDrop = MP_Config_GetBool("l4d2mp_bot_items_drop");
	Slots_ParseLoadout();

	// The game's survivor_limit is the number of survivors it spawns itself. Upstream
	// sets it to the minimum and raises its upper bound so values above 4 work.
	ConVar survivor_limit = FindConVar("survivor_limit");
	survivor_limit.Flags = survivor_limit.Flags & ~FCVAR_NOTIFY;
	survivor_limit.SetBounds(ConVarBound_Lower, true, 1.0);
	survivor_limit.SetBounds(ConVarBound_Upper, true, float(MaxClients));
	MP_GameCvar_SetInt("survivor_limit", g_Slots_iMinSurvivors);

	g_Slots_smSteamIDToObserver = new StringMap();

	HookEvent("player_bot_replace", Slots_OnBotSwap);
	HookEvent("bot_player_replace", Slots_OnBotSwap);
	HookEvent("survivor_rescued", Slots_Event_SurvivorRescued);
	HookEvent("player_bot_replace", Slots_Event_BotReplacedPlayer);
	HookEvent("player_team", Slots_Event_PlayerTeam, EventHookMode_Pre);
	HookEvent("player_spawn", Slots_Event_PlayerSpawn);
	HookEvent("player_death", Slots_Event_PlayerDeath);
	HookEvent("round_start", Slots_Event_RoundStart);
	HookEvent("survival_round_start", Slots_Event_SurvivalRoundStart, EventHookMode_PostNoCopy);
	HookEvent("round_end", Slots_Event_RoundEnd, EventHookMode_PostNoCopy);
	HookEvent("map_transition", Slots_Event_RoundEnd);   // campaign map change (no round_end)
	HookEvent("mission_lost", Slots_Event_RoundEnd);     // team wiped, map restarts (round_end follows)
	HookEvent("finale_win", Slots_Event_RoundEnd);
	HookEvent("finale_start", Slots_Event_FinaleStart, EventHookMode_PostNoCopy);        // some finales don't fire this
	HookEvent("finale_radio_start", Slots_Event_FinaleStart, EventHookMode_PostNoCopy);  // every finale fires this
	HookEvent("gauntlet_finale_start", Slots_Event_FinaleStart, EventHookMode_PostNoCopy); // C5M5, C13M4
	HookEvent("player_disconnect", Slots_Event_PlayerDisconnect, EventHookMode_Pre);
	HookEvent("finale_win", Slots_Event_FinaleWin);
	HookEvent("map_transition", Slots_Event_MapTransition);

	RegAdminCmd("sm_l4d2mp_addbot", Slots_Command_AddBot, ADMFLAG_CHEATS, "sm_l4d2mp_addbot [count] - spawn extra survivor bots (kept until someone takes them over)");
	RegConsoleCmd("sm_join", Slots_Command_Join, "Join the survivors");
	RegConsoleCmd("sm_js", Slots_Command_Join, "Join the survivors");

	AddCommandListener(Slots_ServerCmd_changelevel, "changelevel");

	// Enable runs from the first OnConfigsExecuted, after this map's OnMapStart.
	Slots_OnMapStart();
	return true;
}

// "weapon_smg, weapon_pistol" -> trimmed list of give names.
static void Slots_ParseLoadout()
{
	char value[512];
	MP_Config_GetString("l4d2mp_spawn_loadout", value, sizeof(value));

	char parts[SLOTS_MAX_LOADOUT + 1][64];
	int count = ExplodeString(value, ",", parts, sizeof(parts), sizeof(parts[]));
	if (count > SLOTS_MAX_LOADOUT)
	{
		MP_Log("slots", "l4d2mp_spawn_loadout has more than %d items; the rest are ignored", SLOTS_MAX_LOADOUT);
		count = SLOTS_MAX_LOADOUT;
	}

	g_Slots_iLoadoutCount = 0;
	for (int i = 0; i < count; i++)
	{
		TrimString(parts[i]);
		if (parts[i][0] != '\0')
		{
			strcopy(g_Slots_sLoadout[g_Slots_iLoadoutCount++], sizeof(g_Slots_sLoadout[]), parts[i]);
		}
	}
}

void Slots_OnMapStart()
{
	for (int i = 0; i < sizeof(g_Slots_sWeaponModels); i++)
	{
		PrecacheModel(g_Slots_sWeaponModels[i], true);
	}

	g_Slots_bEnableKick = false;
	g_Slots_bPluginHasStarted = false;
	g_Slots_bLeftSafeRoom = false;
}

void Slots_OnMapEnd()
{
	Slots_ClearDefault();
	Slots_ResetTimer();
}

// Upstream also starts auto-join from OnClientPutInServer, but only without Steam ID
// validation; with it (hard-coded) auto-join starts here.
void Slots_OnClientPostAdminCheck(int client)
{
	if (IsFakeClient(client))
	{
		return;
	}

	char steamid[32];
	if (!GetClientAuthId(client, AuthId_SteamID64, steamid, sizeof(steamid), true))
	{
		return;
	}

	// Players who were spectating at the last map change stay spectators.
	if (!g_Slots_smSteamIDToObserver.ContainsKey(steamid) && !L4D_HasPlayerControlledZombies())
	{
		g_Slots_bMaxLimitReached[client] = false;
		CreateTimer(SLOTS_DELAY_CHANGETEAM_NEWPLAYER, Slots_Timer_NewPlayerAutoJoinTeam_Coop, GetClientUserId(client), TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	}

	g_Slots_smSteamIDToObserver.Remove(steamid);
	g_Slots_bSteamAuthorized[client] = true;
}

void Slots_OnClientDisconnect(int client)
{
	g_Slots_bSteamAuthorized[client] = false;
}
