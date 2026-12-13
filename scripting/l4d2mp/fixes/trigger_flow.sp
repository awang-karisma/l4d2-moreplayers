/*
 * Module trigger_flow: maps (mostly custom) gate progress with
 * filter_activator_model entities that accept only the map's own survivor models.
 * With the other survivor set, or duplicate characters from both sets, the filter
 * fails and the map softlocks. Treat each character as its counterpart in the
 * map's set.
 *
 * Upstream: Survivor Set Trigger Fix (l4d2_trigger_flow_fix) 1.0h-2026/1/27
 *           by gabuch2, Harry
 *           https://forums.alliedmods.net/showthread.php?t=339155
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_trigger_flow_fix
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Changes from upstream:
 *   - sm_l4d2_survivorsetfix_enabled is l4d2mp_fix_trigger_flow (read at start).
 *   - The four OnFail switches (team 2/4 x L4D1/L4D2 map) are one lookup with the
 *     same character -> model mapping (TriggerFlow_ExpectedModel).
 *   - Functions prefixed TriggerFlow_.
 */

#define TRIGGERFLOW_MODEL_BILL     "models/survivors/survivor_namvet.mdl"
#define TRIGGERFLOW_MODEL_FRANCIS  "models/survivors/survivor_biker.mdl"
#define TRIGGERFLOW_MODEL_LOUIS    "models/survivors/survivor_manager.mdl"
#define TRIGGERFLOW_MODEL_ZOEY     "models/survivors/survivor_teenangst.mdl"
#define TRIGGERFLOW_MODEL_NICK     "models/survivors/survivor_gambler.mdl"
#define TRIGGERFLOW_MODEL_ROCHELLE "models/survivors/survivor_producer.mdl"
#define TRIGGERFLOW_MODEL_COACH    "models/survivors/survivor_coach.mdl"
#define TRIGGERFLOW_MODEL_ELLIS    "models/survivors/survivor_mechanic.mdl"

#define TRIGGERFLOW_TEAM_SURVIVOR 2
#define TRIGGERFLOW_TEAM_HOLDOUT  4

static bool g_TriggerFlow_bMapIsL4D1Set;

bool TriggerFlow_Setup(GameData gd, char[] error, int maxlen)
{
	#pragma unused gd
	#pragma unused error
	#pragma unused maxlen
	return true;
}

bool TriggerFlow_Enable(char[] error, int maxlen)
{
	#pragma unused error
	#pragma unused maxlen
	HookEntityOutput("filter_activator_model", "OnPass", TriggerFlow_OnCheckActivatorModel);
	HookEntityOutput("filter_activator_model", "OnFail", TriggerFlow_OnCheckActivatorModel);
	TriggerFlow_OnMapStart(); // Enable runs after the first map's OnMapStart
	return true;
}

void TriggerFlow_OnMapStart()
{
	CreateTimer(1.0, TriggerFlow_Timer_OnMapStart, _, TIMER_FLAG_NO_MAPCHANGE);
}

static Action TriggerFlow_Timer_OnMapStart(Handle timer)
{
	if (L4D_GetPointer(POINTER_MISSIONINFO) != Address_Null)
	{
		g_TriggerFlow_bMapIsL4D1Set = L4D2_GetSurvivorSetMap() == 1;
	}
	else
	{
		g_TriggerFlow_bMapIsL4D1Set = true;
	}
	return Plugin_Continue;
}

// The model a filter would expect from this character on this map. Characters are
// grouped with their counterpart from the other set (L4D1 map: Francis/Ellis,
// Louis/Coach, Zoey/Rochelle, Bill/Nick; L4D2 map: Francis/Coach, Louis/Ellis,
// Zoey/Rochelle, Bill/Nick). Survivors get the map's set, holdouts the other one.
static void TriggerFlow_ExpectedModel(int character, bool holdout, char[] model, int maxlen)
{
	int group;
	if (g_TriggerFlow_bMapIsL4D1Set)
	{
		// L4D1 numbering: Bill 0, Zoey 1, Louis 2, Francis 3, Nick 4, Rochelle 5, Coach 6, Ellis 7
		switch (character)
		{
			case 3, 7: group = 0;
			case 2, 6: group = 1;
			case 1, 5: group = 2;
			default: group = 3;
		}
		static const char survivor[][] = { TRIGGERFLOW_MODEL_FRANCIS, TRIGGERFLOW_MODEL_LOUIS, TRIGGERFLOW_MODEL_ZOEY, TRIGGERFLOW_MODEL_BILL };
		static const char other[][] = { TRIGGERFLOW_MODEL_ELLIS, TRIGGERFLOW_MODEL_COACH, TRIGGERFLOW_MODEL_ROCHELLE, TRIGGERFLOW_MODEL_NICK };
		strcopy(model, maxlen, holdout ? other[group] : survivor[group]);
	}
	else
	{
		// L4D2 numbering: Nick 0, Rochelle 1, Coach 2, Ellis 3, Bill 4, Zoey 5, Francis 6, Louis 7
		switch (character)
		{
			case 6, 2: group = 0;
			case 7, 3: group = 1;
			case 5, 1: group = 2;
			default: group = 3;
		}
		static const char survivor[][] = { TRIGGERFLOW_MODEL_COACH, TRIGGERFLOW_MODEL_ELLIS, TRIGGERFLOW_MODEL_ROCHELLE, TRIGGERFLOW_MODEL_NICK };
		static const char other[][] = { TRIGGERFLOW_MODEL_FRANCIS, TRIGGERFLOW_MODEL_LOUIS, TRIGGERFLOW_MODEL_ZOEY, TRIGGERFLOW_MODEL_BILL };
		strcopy(model, maxlen, holdout ? other[group] : survivor[group]);
	}
}

// Is this one of the four models of a set (the map's set, or the other one)?
static bool TriggerFlow_IsSetModel(const char[] model, bool l4d1Set)
{
	if (l4d1Set)
	{
		return StrEqual(model, TRIGGERFLOW_MODEL_BILL, false) || StrEqual(model, TRIGGERFLOW_MODEL_LOUIS, false)
			|| StrEqual(model, TRIGGERFLOW_MODEL_FRANCIS, false) || StrEqual(model, TRIGGERFLOW_MODEL_ZOEY, false);
	}
	return StrEqual(model, TRIGGERFLOW_MODEL_NICK, false) || StrEqual(model, TRIGGERFLOW_MODEL_COACH, false)
		|| StrEqual(model, TRIGGERFLOW_MODEL_ELLIS, false) || StrEqual(model, TRIGGERFLOW_MODEL_ROCHELLE, false);
}

static Action TriggerFlow_OnCheckActivatorModel(const char[] output, int iCaller, int iActivator, float fDelay)
{
	if (iActivator == 0 || iActivator > MaxClients)
	{
		return Plugin_Continue; // only players
	}

	int iTeam = GetClientTeam(iActivator);
	if (iTeam != TRIGGERFLOW_TEAM_SURVIVOR && iTeam != TRIGGERFLOW_TEAM_HOLDOUT)
	{
		return Plugin_Continue;
	}

	int iEnt = EntRefToEntIndex(iCaller);
	char sModelName[PLATFORM_MAX_PATH];
	bool bNegated = GetEntProp(iEnt, Prop_Data, "m_bNegated") == 1;
	GetEntPropString(iEnt, Prop_Data, "m_iFilterModel", sModelName, sizeof(sModelName));
	bool holdout = iTeam == TRIGGERFLOW_TEAM_HOLDOUT;
	bool bShouldTrigger;

	if (StrEqual("OnPass", output))
	{
		// Survivors can't pass a filter meant for the holdout team's set, and the
		// other way round.
		bShouldTrigger = TriggerFlow_IsSetModel(sModelName, holdout ? !g_TriggerFlow_bMapIsL4D1Set : g_TriggerFlow_bMapIsL4D1Set);
		if (bNegated)
		{
			bShouldTrigger = !bShouldTrigger;
		}
		return bShouldTrigger ? Plugin_Continue : Plugin_Handled;
	}

	if (StrEqual("OnFail", output))
	{
		// Failed: pass it if the filter wants this character's counterpart.
		char expected[PLATFORM_MAX_PATH];
		TriggerFlow_ExpectedModel(GetEntProp(iActivator, Prop_Send, "m_survivorCharacter"), holdout, expected, sizeof(expected));
		bShouldTrigger = StrEqual(sModelName, expected, false);
		if (bNegated)
		{
			bShouldTrigger = !bShouldTrigger;
		}
		if (bShouldTrigger)
		{
			FireEntityOutput(iCaller, "OnPass", iActivator, fDelay);
			return Plugin_Handled;
		}
	}
	return Plugin_Continue;
}
