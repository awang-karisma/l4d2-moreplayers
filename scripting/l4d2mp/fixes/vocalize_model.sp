/*
 * Module vocalize_model: survivors speak with the voice of their model, not of
 * their character slot. And when a map's scripted conversation (func_orator,
 * rescue radios) needs the map's own survivor set to answer, a survivor from the
 * other set temporarily becomes their counterpart for 3 s so the conversation
 * doesn't stall.
 *
 * Upstream: Voice based on model (l4d2_vocalizebasedmodel) 1.0h-2026/1/27
 *           by TBK Duy, Harry
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d2_vocalizebasedmodel
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Changes from upstream:
 *   - The AcceptInput offset is our gamedata's CBaseEntity::AcceptInput (shared
 *     with finale_start).
 *   - The L4D_OnSpeakResponseConcept_Pre forward is implemented once in this file
 *     and does nothing unless the module is active.
 *   - The eight XxxVoice functions are one table; the late-load loop is dropped.
 *   - Functions and globals prefixed VocalizeModel_.
 */

#define VOCALIZEMODEL_SPEAK_TIME 3.0

// L4D1 map character numbering / L4D2 map character numbering
#define VOCALIZEMODEL_L4D1_BILL     0
#define VOCALIZEMODEL_L4D1_ZOEY     1
#define VOCALIZEMODEL_L4D1_LOUIS    2
#define VOCALIZEMODEL_L4D1_FRANCIS  3
#define VOCALIZEMODEL_L4D2_NICK     0
#define VOCALIZEMODEL_L4D2_ROCHELLE 1
#define VOCALIZEMODEL_L4D2_COACH    2
#define VOCALIZEMODEL_L4D2_ELLIS    3

static DynamicHook g_VocalizeModel_hAcceptInput;
static bool g_VocalizeModel_bMapIsL4D1Set;
static Handle g_VocalizeModel_hRestoreTimer[MAXPLAYERS + 1];

bool VocalizeModel_Setup(GameData gd, char[] error, int maxlen)
{
	int offset;
	if (!MP_GD_GetOffset(gd, "CBaseEntity::AcceptInput", offset, error, maxlen))
	{
		return false;
	}

	g_VocalizeModel_hAcceptInput = new DynamicHook(offset, HookType_Entity, ReturnType_Bool, ThisPointer_CBaseEntity);
	g_VocalizeModel_hAcceptInput.AddParam(HookParamType_CharPtr);
	g_VocalizeModel_hAcceptInput.AddParam(HookParamType_CBaseEntity);
	g_VocalizeModel_hAcceptInput.AddParam(HookParamType_CBaseEntity);
	g_VocalizeModel_hAcceptInput.AddParam(HookParamType_Object, 20);
	g_VocalizeModel_hAcceptInput.AddParam(HookParamType_Int);
	return true;
}

bool VocalizeModel_Enable(char[] error, int maxlen)
{
	#pragma unused error
	#pragma unused maxlen
	VocalizeModel_OnMapStart(); // Enable runs after the first map's OnMapStart
	return true;
}

void VocalizeModel_OnMapStart()
{
	CreateTimer(1.0, VocalizeModel_Timer_OnMapStart, _, TIMER_FLAG_NO_MAPCHANGE);
}

static Action VocalizeModel_Timer_OnMapStart(Handle timer)
{
	if (L4D_GetPointer(POINTER_MISSIONINFO) != Address_Null)
	{
		g_VocalizeModel_bMapIsL4D1Set = L4D2_GetSurvivorSetMap() == 1;
	}
	else
	{
		g_VocalizeModel_bMapIsL4D1Set = true;
	}
	return Plugin_Continue;
}

void VocalizeModel_OnClientPutInServer(int client)
{
	SDKHook(client, SDKHook_PostThinkPost, VocalizeModel_OnPostThinkPost);
}

void VocalizeModel_OnClientDisconnect(int client)
{
	delete g_VocalizeModel_hRestoreTimer[client];
}

void VocalizeModel_OnEntityCreated(int entity, const char[] classname)
{
	if (classname[0] == 'f' && strncmp(classname, "func_orator", 11, false) == 0)
	{
		g_VocalizeModel_hAcceptInput.HookEntity(Hook_Pre, entity, VocalizeModel_AcceptInput_FuncOrator);
	}
}

public void L4D_OnSpeakResponseConcept_Pre(int entity)
{
	if (!MP_IsModuleActive(Module_VocalizeModel))
	{
		return;
	}
	if (0 < entity <= MaxClients && IsClientInGame(entity) && IsPlayerAlive(entity) && GetClientTeam(entity) == L4D_TEAM_SURVIVOR)
	{
		VocalizeModel_TryToFixMapFlow(entity);
	}
}

static void VocalizeModel_OnPostThinkPost(int client)
{
	if (!IsPlayerAlive(client) || g_VocalizeModel_hRestoreTimer[client] != null)
	{
		return;
	}
	if (GetClientTeam(client) == 2)
	{
		VocalizeModel_SetVoice(client, VocalizeModel_ModelIndex(client));
	}
}

static MRESReturn VocalizeModel_AcceptInput_FuncOrator(int pThis, DHookReturn hReturn, DHookParam hParams)
{
	if (hParams.IsNull(2))
	{
		return MRES_Ignored;
	}

	static char sCommand[64];
	hParams.GetString(1, sCommand, sizeof(sCommand));
	int activator = hParams.Get(2);
	if (activator > 0 && activator <= MaxClients && IsClientInGame(activator) && IsPlayerAlive(activator)
		&& GetClientTeam(activator) == L4D_TEAM_SURVIVOR
		&& strcmp(sCommand, "SpeakResponseConcept", false) == 0)
	{
		VocalizeModel_TryToFixMapFlow(activator);
	}
	return MRES_Ignored;
}

// Model letter at index 29 of "models/survivors/survivor_<name>.mdl" -> voice index:
// 0 Nick, 1 Rochelle, 2 Coach, 3 Ellis, 4 Bill, 5 Zoey, 6 Francis, 7 Louis, -1 unknown.
static int VocalizeModel_ModelIndex(int client)
{
	static char sModel[31];
	GetEntPropString(client, Prop_Data, "m_ModelName", sModel, sizeof(sModel));
	switch (sModel[29])
	{
		case 'b': return 0; // gamBler (Nick)
		case 'd': return 1; // proDucer (Rochelle)
		case 'c': return 2; // coaCh
		case 'h': return 3; // mecHanic (Ellis)
		case 'v': return 4; // namVet (Bill)
		case 'n': return 5; // teeNangst (Zoey)
		case 'e': return 6; // bikEr (Francis)
		case 'a': return 7; // manAger (Louis)
	}
	return -1;
}

static void VocalizeModel_SetVoice(int client, int voice)
{
	static const char contexts[][] = {
		"who:Gambler:0", "who:Producer:0", "who:Coach:0", "who:Mechanic:0",
		"who:NamVet:0", "who:TeenGirl:0", "who:Biker:0", "who:Manager:0"
	};
	if (voice < 0)
	{
		return;
	}
	SetVariantString(contexts[voice]);
	AcceptEntityInput(client, "AddContext");
}

// A survivor from the other set answers a map conversation: become the map set's
// counterpart for VOCALIZEMODEL_SPEAK_TIME seconds.
static void VocalizeModel_TryToFixMapFlow(int client)
{
	if (g_VocalizeModel_hRestoreTimer[client] != null)
	{
		return;
	}

	int voice = VocalizeModel_ModelIndex(client);
	int character, newVoice;
	if (g_VocalizeModel_bMapIsL4D1Set)
	{
		switch (voice)
		{
			case 2: { character = VOCALIZEMODEL_L4D1_LOUIS; newVoice = 7; }   // Coach -> Louis
			case 0, -1: { character = VOCALIZEMODEL_L4D1_BILL; newVoice = 4; } // Nick/unknown -> Bill
			case 1: { character = VOCALIZEMODEL_L4D1_ZOEY; newVoice = 5; }    // Rochelle -> Zoey
			case 3: { character = VOCALIZEMODEL_L4D1_FRANCIS; newVoice = 6; } // Ellis -> Francis
			default: return; // already an L4D1 survivor
		}
	}
	else
	{
		switch (voice)
		{
			case 4, -1: { character = VOCALIZEMODEL_L4D2_NICK; newVoice = 0; } // Bill/unknown -> Nick
			case 5: { character = VOCALIZEMODEL_L4D2_ROCHELLE; newVoice = 1; } // Zoey -> Rochelle
			case 6: { character = VOCALIZEMODEL_L4D2_COACH; newVoice = 2; }    // Francis -> Coach
			case 7: { character = VOCALIZEMODEL_L4D2_ELLIS; newVoice = 3; }    // Louis -> Ellis
			default: return; // already an L4D2 survivor
		}
	}

	int oldCharacter = GetEntProp(client, Prop_Send, "m_survivorCharacter");
	SetEntProp(client, Prop_Send, "m_survivorCharacter", character);
	VocalizeModel_SetVoice(client, newVoice);

	DataPack hPack;
	g_VocalizeModel_hRestoreTimer[client] = CreateDataTimer(VOCALIZEMODEL_SPEAK_TIME, VocalizeModel_Timer_Restore, hPack);
	hPack.WriteCell(client);
	hPack.WriteCell(GetClientUserId(client));
	hPack.WriteCell(oldCharacter);
}

static Action VocalizeModel_Timer_Restore(Handle timer, DataPack hPack)
{
	hPack.Reset();
	int index = hPack.ReadCell();
	int client = GetClientOfUserId(hPack.ReadCell());
	int character = hPack.ReadCell();
	g_VocalizeModel_hRestoreTimer[index] = null;

	if (client && IsClientInGame(client) && GetClientTeam(client) == 2
		&& GetEntProp(client, Prop_Send, "m_survivorCharacter") != character)
	{
		SetEntProp(client, Prop_Send, "m_survivorCharacter", character);
	}
	return Plugin_Continue;
}
