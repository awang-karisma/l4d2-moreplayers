/*
 * Module target_replace (optional, needs the Actions extension): when a bot takes
 * over from a survivor or the other way round, common infected, witches, smokers
 * and boomers keep targeting the client that left. Point their actions at the
 * replacement. Happens far more often with 5+ survivors (idle, join, takeover).
 *
 * Upstream: [L4D & 2] Fix Target Replace 1.3 by Forgetest
 *           https://github.com/Target5150/MoYu_Server_Stupid_Plugins/tree/master/The%20Last%20Stand/l4d_fix_target_replace
 * License:  GPL-3.0 (Target5150/MoYu_Server_Stupid_Plugins)
 *
 * Changes from upstream:
 *   - The four l4d_fix_target_replace_<class> cvars are gone: the module is on or off
 *     as a whole (l4d2mp_fix_target_replace).
 *   - EHANDLE <-> entity conversion uses SourceMod entity references (an EHANDLE with
 *     bit 31 set) instead of temporarily writing the world's m_hOwnerEntity.
 *   - Upstream checks `action` instead of `nextAction` before using the witch's next
 *     action under InfectedStandingActivity; this checks `nextAction`.
 *   - The Actions include is compiled optional; the module is unavailable without
 *     the extension. Functions prefixed TargetReplace_.
 */

#undef REQUIRE_EXTENSIONS
#include <actions>
#define REQUIRE_EXTENSIONS

#define TARGETREPLACE_STATE_TONGUE_EXTENDING 2

bool TargetReplace_Setup(GameData gd, char[] error, int maxlen)
{
	#pragma unused gd
	#pragma unused error
	#pragma unused maxlen
	// The Actions extension check is MODFLAG_NEEDS_ACTIONS in core/modules.sp.
	return true;
}

bool TargetReplace_Enable(char[] error, int maxlen)
{
	#pragma unused error
	#pragma unused maxlen
	HookEvent("player_bot_replace", TargetReplace_Event_PlayerBotReplace);
	HookEvent("bot_player_replace", TargetReplace_Event_BotPlayerReplace);
	return true;
}

static void TargetReplace_Event_PlayerBotReplace(Event event, const char[] name, bool dontBroadcast)
{
	TargetReplace_HandlePlayerReplace(event.GetInt("bot"), event.GetInt("player"));
}

static void TargetReplace_Event_BotPlayerReplace(Event event, const char[] name, bool dontBroadcast)
{
	TargetReplace_HandlePlayerReplace(event.GetInt("player"), event.GetInt("bot"));
}

static void TargetReplace_HandlePlayerReplace(int replacerUserId, int meUserId)
{
	int replacer = GetClientOfUserId(replacerUserId);
	int me = GetClientOfUserId(meUserId);
	if (!replacer || !IsClientInGame(replacer) || !me || !IsClientInGame(me))
	{
		return;
	}
	if (GetClientTeam(replacer) != 2)
	{
		return;
	}
	TargetReplace_NotifyNextbot(replacer, me);
}

static void TargetReplace_NotifyNextbot(int newTarget, int oldTarget)
{
	int entity = MaxClients + 1;
	while ((entity = FindEntityByClassname(entity, "infected")) != INVALID_ENT_REFERENCE)
	{
		TargetReplace_ReplaceActionVictim(entity, "InfectedAttack", newTarget, oldTarget);
		TargetReplace_ReplaceActionVictim(entity, "PunchVictim", newTarget, oldTarget);
	}

	entity = MaxClients + 1;
	while ((entity = FindEntityByClassname(entity, "witch")) != INVALID_ENT_REFERENCE)
	{
		TargetReplace_ReplaceActionVictim(entity, "WitchAttack", newTarget, oldTarget);
		TargetReplace_ReplaceActionVictim(entity, "WitchKillIncapVictim", newTarget, oldTarget);
		TargetReplace_ReplaceActionVictim(entity, "InfectedStandingActivity", newTarget, oldTarget);
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsFakeClient(i) || GetClientTeam(i) != 3 || !IsPlayerAlive(i))
		{
			continue;
		}

		switch (GetEntProp(i, Prop_Send, "m_zombieClass"))
		{
			case 1: // smoker
			{
				TargetReplace_ReplaceActionVictim(i, "SmokerTongueVictim", newTarget, oldTarget);

				int ability = GetEntPropEnt(i, Prop_Send, "m_customAbility");
				if (ability != -1 && TargetReplace_IsAbilityTongue(ability)
					&& GetEntProp(ability, Prop_Send, "m_tongueState") == TARGETREPLACE_STATE_TONGUE_EXTENDING
					&& GetEntPropEnt(ability, Prop_Send, "m_currentTipTarget") == oldTarget)
				{
					SetEntPropEnt(ability, Prop_Send, "m_currentTipTarget", newTarget);
				}
			}
			case 2: // boomer
			{
				TargetReplace_ReplaceActionVictim(i, "BoomerVomitOnVictim", newTarget, oldTarget);
			}
		}
	}
}

static bool TargetReplace_IsAbilityTongue(int ability)
{
	char cls[64];
	return GetEdictClassname(ability, cls, sizeof(cls)) && !strcmp(cls, "ability_tongue");
}

static void TargetReplace_ReplaceActionVictim(int entity, const char[] name, int newTarget, int oldTarget)
{
	BehaviorAction action = ActionsManager.GetAction(entity, name);
	if (action == INVALID_ACTION)
	{
		return;
	}

	if (!strcmp(name, "InfectedStandingActivity"))
	{
		// The witch's queued WitchKillIncapVictim isn't active yet, so it can't be
		// looked up by name: it is this action's next action (offset 68).
		BehaviorAction nextAction = action.Get(68, NumberType_Int32);
		if (nextAction != INVALID_ACTION)
		{
			TargetReplace_SetActionVictim(nextAction, "WitchKillIncapVictim", newTarget, oldTarget);
		}
		return;
	}

	TargetReplace_SetActionVictim(action, name, newTarget, oldTarget);
}

static void TargetReplace_SetActionVictim(BehaviorAction action, const char[] name, int newTarget, int oldTarget)
{
	int offs = !strcmp(name, "PunchVictim") ? 88 : 52;

	int ehandle = action.Get(offs);
	if (TargetReplace_EHandleToEntity(ehandle) != oldTarget)
	{
		return;
	}

	action.Set(offs, TargetReplace_EntityToEHandle(newTarget));

	if (!strcmp(name, "WitchAttack"))
	{
		action.Set(56, GetEntProp(newTarget, Prop_Send, "m_survivorCharacter"));
	}
}

// A networked entity's SourceMod reference is its EHANDLE value with bit 31 set.
static int TargetReplace_EHandleToEntity(int ehandle)
{
	if (ehandle == -1)
	{
		return -1;
	}
	return EntRefToEntIndex(ehandle | (1 << 31));
}

static int TargetReplace_EntityToEHandle(int entity)
{
	return EntIndexToEntRef(entity) & ~(1 << 31);
}
