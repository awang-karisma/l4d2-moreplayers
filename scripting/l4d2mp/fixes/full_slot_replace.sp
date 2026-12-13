/*
 * Module full_slot_replace: when every client slot is used, the bot that should
 * replace a leaving or idling player can't spawn, so the survivor (with their items)
 * or special infected simply vanishes, sometimes leaving a pinned survivor stuck.
 * Also kicks SI bots that took over from human players.
 *
 * Upstream: [L4D1/2] Fix No Bot Replace Bot (l4d_full_slot_bot_replace_fix) 1.1h
 *           by Forgetest, Harry (a variant of Forgetest's l4d_fix_bot_replace)
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_full_slot_bot_replace_fix
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Changes from upstream:
 *   - Cvars dropped: _enable is l4d2mp_fix_full_slot_replace; _kick_delay is
 *     hard-coded to the upstream default 0.1 s.
 *   - The MaxClients != 31 warnings are dropped; core/toolz.sp checks the slot budget.
 *   - GameDataWrapper replaced by core/gamedata.sp + core/detour.sp (soft failure).
 *   - L4D1 removed; functions and globals prefixed FullSlotReplace_.
 *
 * Behavior, when the server is full and a human's bot replacement can't spawn:
 *   survivor, not pinned:  drop every weapon and item, then leave without dying;
 *   survivor, pinned:      die, then switch team;
 *   live SI or tank:       die, then switch team (ghosts are ignored).
 */

#define FULLSLOTREPLACE_KICK_DELAY 0.1
#define FULLSLOTREPLACE_ZC_TANK    8
#define FULLSLOTREPLACE_TEAM_SURVIVOR 2
#define FULLSLOTREPLACE_TEAM_INFECTED 3

static DynamicDetour g_FullSlotReplace_hSurvivorSave;
static DynamicDetour g_FullSlotReplace_hZombieSave;

static int g_FullSlotReplace_iOffs_SecondaryHiddenWeaponPreDead = -1;
static int g_FullSlotReplace_iOffs_SecondaryWeaponDoublePistolPreDead = -1;
static int g_FullSlotReplace_iOffs_SecondaryWeaponIDPreDead = -1;

bool FullSlotReplace_Setup(GameData gd, char[] error, int maxlen)
{
	// Unnamed members after m_knockdownTimer, as upstream reads them.
	int knockdown = FindSendPropInfo("CTerrorPlayer", "m_knockdownTimer");
	if (knockdown <= 0)
	{
		strcopy(error, maxlen, "netprop CTerrorPlayer::m_knockdownTimer not found");
		return false;
	}
	g_FullSlotReplace_iOffs_SecondaryWeaponIDPreDead = knockdown + 108;          // secondary weapon ID before death
	g_FullSlotReplace_iOffs_SecondaryWeaponDoublePistolPreDead = knockdown + 112; // dual pistols before death
	g_FullSlotReplace_iOffs_SecondaryHiddenWeaponPreDead = knockdown + 116;       // non-pistol secondary EHandle before death

	return MP_Detour_Setup(gd, "l4d2mp::SurvivorReplacement::Save", g_FullSlotReplace_hSurvivorSave, error, maxlen)
		&& MP_Detour_Setup(gd, "l4d2mp::ZombieReplacement::Save", g_FullSlotReplace_hZombieSave, error, maxlen);
}

bool FullSlotReplace_Enable(char[] error, int maxlen)
{
	if (!MP_Detour_Enable(g_FullSlotReplace_hSurvivorSave, Hook_Pre, FullSlotReplace_DTR_PlayerReplacement_Save, error, maxlen)
		|| !MP_Detour_Enable(g_FullSlotReplace_hZombieSave, Hook_Pre, FullSlotReplace_DTR_PlayerReplacement_Save, error, maxlen))
	{
		return false;
	}

	HookEvent("player_bot_replace", FullSlotReplace_PlayerBotReplace);
	return true;
}

static void FullSlotReplace_PlayerBotReplace(Event hEvent, const char[] eName, bool dontBroadcast)
{
	int iUserID = hEvent.GetInt("bot");
	int iBot = GetClientOfUserId(iUserID);

	if (iBot && IsClientInGame(iBot) && GetClientTeam(iBot) == FULLSLOTREPLACE_TEAM_INFECTED && IsFakeClient(iBot))
	{
		CreateTimer(FULLSLOTREPLACE_KICK_DELAY, FullSlotReplace_Timer_KillBotDelay, iUserID, TIMER_FLAG_NO_MAPCHANGE);
	}
}

static MRESReturn FullSlotReplace_DTR_PlayerReplacement_Save(DHookParam hParams)
{
	if (hParams.IsNull(1))
	{
		return MRES_Ignored;
	}

	int client = hParams.Get(1);
	if (client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
	{
		return MRES_Ignored;
	}

	if (GetClientCount(false) < MaxClients)
	{
		return MRES_Ignored;
	}

	switch (GetClientTeam(client))
	{
		case FULLSLOTREPLACE_TEAM_SURVIVOR:
		{
			if (L4D_GetPinnedInfected(client) <= 0)
			{
				int active = GetEntPropEnt(client, Prop_Data, "m_hActiveWeapon");
				int weapon;
				for (int i = 4; i >= 0; i--)
				{
					if (i == 1 && L4D_IsPlayerIncapacitated(client))
					{
						if (active == GetPlayerWeaponSlot(client, 1))
						{
							active = -1;
						}

						weapon = GetEntDataEnt2(client, g_FullSlotReplace_iOffs_SecondaryHiddenWeaponPreDead);
						if (weapon > MaxClients && active != weapon && GetEntPropEnt(weapon, Prop_Send, "m_hOwnerEntity") == client)
						{
							SDKHooks_DropWeapon(client, weapon);
							SetEntData(client, g_FullSlotReplace_iOffs_SecondaryWeaponIDPreDead, 1);
							SetEntData(client, g_FullSlotReplace_iOffs_SecondaryWeaponDoublePistolPreDead, 0);
							SetEntData(client, g_FullSlotReplace_iOffs_SecondaryHiddenWeaponPreDead, -1);
							continue;
						}
					}

					weapon = GetPlayerWeaponSlot(client, i);
					if (weapon > MaxClients && active != weapon && GetEntPropEnt(weapon, Prop_Send, "m_hOwnerEntity") == client)
					{
						SDKHooks_DropWeapon(client, weapon);
					}
				}

				if (active != -1)
				{
					SDKHooks_DropWeapon(client, active);
				}

				return MRES_Ignored;
			}
		}
		case FULLSLOTREPLACE_TEAM_INFECTED:
		{
			if (L4D_IsPlayerGhost(client))
			{
				return MRES_Ignored;
			}
		}
	}

	ForcePlayerSuicide(client);
	FullSlotReplace_CleanMusic(client);
	return MRES_Supercede;
}

static Action FullSlotReplace_Timer_KillBotDelay(Handle hTimer, any iUserID)
{
	int iBot = GetClientOfUserId(iUserID);
	if (iBot && IsClientInGame(iBot) && IsPlayerAlive(iBot) && FullSlotReplace_ShouldBeKicked(iBot))
	{
		ForcePlayerSuicide(iBot);
		KickClient(iBot, "bot");
	}

	return Plugin_Continue;
}

static bool FullSlotReplace_ShouldBeKicked(int iBot)
{
	if (GetClientTeam(iBot) == FULLSLOTREPLACE_TEAM_INFECTED && GetEntProp(iBot, Prop_Send, "m_zombieClass") == FULLSLOTREPLACE_ZC_TANK)
	{
		return false;
	}
	return true;
}

static void FullSlotReplace_CleanMusic(int client)
{
	L4D_StopMusic(client, "Event.SurvivorDeath");
	L4D_StopMusic(client, "Event.ScenarioLose");
}
