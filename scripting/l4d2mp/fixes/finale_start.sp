/*
 * Module finale_start: maps that start their finale with the ForceFinaleStart input
 * (c1m4, c6m3, ...) fail when any survivor is outside a FINALE nav area, which is
 * far more likely with 8 survivors. While that input runs, mark every nav area
 * FINALE, then restore them.
 *
 * Upstream: l4d_forcefinalestart_fix 1.0-2026/10/24 by Harry
 *           https://github.com/fbef0102/L4D1_2-Plugins/tree/master/l4d_forcefinalestart_fix
 * License:  GPL-3.0 (fbef0102/L4D1_2-Plugins)
 *
 * Changes from upstream:
 *   - The AcceptInput offset is our gamedata's CBaseEntity::AcceptInput (upstream
 *     reads it from Left4DHooks' gamedata file).
 *   - l4d_forcefinalestart_fix_enable is l4d2mp_fix_finale_start (read at start).
 *   - The "Use" input branches, which return MRES_Ignored either way, aren't ported.
 *   - L4D1 trigger_finale_dlc3 branch removed; functions prefixed FinaleStart_.
 */

#define FINALESTART_NAV_FINALE 64

static DynamicHook g_FinaleStart_hAcceptInput;
static bool g_FinaleStart_bIsFinalMap;
static bool g_FinaleStart_bFinaleStarted;
static ArrayList g_FinaleStart_aAreasWithoutFinale;

bool FinaleStart_Setup(GameData gd, char[] error, int maxlen)
{
	int offset;
	if (!MP_GD_GetOffset(gd, "CBaseEntity::AcceptInput", offset, error, maxlen))
	{
		return false;
	}

	g_FinaleStart_hAcceptInput = new DynamicHook(offset, HookType_Entity, ReturnType_Bool, ThisPointer_CBaseEntity);
	g_FinaleStart_hAcceptInput.AddParam(HookParamType_CharPtr);
	g_FinaleStart_hAcceptInput.AddParam(HookParamType_CBaseEntity);
	g_FinaleStart_hAcceptInput.AddParam(HookParamType_CBaseEntity);
	// variant_t: a union of 12 bytes (float[3]) plus two ints
	g_FinaleStart_hAcceptInput.AddParam(HookParamType_Object, 20, DHookPass_ByVal | DHookPass_ODTOR | DHookPass_OCTOR | DHookPass_OASSIGNOP);
	g_FinaleStart_hAcceptInput.AddParam(HookParamType_Int);
	return true;
}

bool FinaleStart_Enable(char[] error, int maxlen)
{
	#pragma unused error
	#pragma unused maxlen
	g_FinaleStart_aAreasWithoutFinale = new ArrayList();
	HookEvent("round_start", FinaleStart_Event_RoundStart, EventHookMode_PostNoCopy);
	FinaleStart_OnMapStart(); // Enable runs after the first map's OnMapStart
	return true;
}

void FinaleStart_OnMapStart()
{
	g_FinaleStart_bIsFinalMap = L4D_IsMissionFinalMap(true);
}

void FinaleStart_OnEntityCreated(int entity, const char[] classname)
{
	if (classname[0] == 't' && strcmp(classname, "trigger_finale") == 0)
	{
		RequestFrame(FinaleStart_OnNextFrame_TriggerFinale, EntIndexToEntRef(entity));
	}
}

static void FinaleStart_Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_FinaleStart_bFinaleStarted = false;
}

static void FinaleStart_OnFinaleStart(const char[] output, int caller, int activator, float delay)
{
	g_FinaleStart_bFinaleStarted = true;
}

static void FinaleStart_OnNextFrame_TriggerFinale(int entityRef)
{
	if (!g_FinaleStart_bIsFinalMap)
	{
		return;
	}

	int entity = EntRefToEntIndex(entityRef);
	if (entity == INVALID_ENT_REFERENCE)
	{
		return;
	}

	// Maps with several trigger_finale entities are left alone, as upstream.
	int other = MaxClients + 1;
	int count;
	while ((other = FindEntityByClassname(other, "trigger_finale")) != -1)
	{
		count++;
	}
	if (count > 1)
	{
		char map[64];
		GetCurrentMap(map, sizeof(map));
		MP_LogOncePerMap("finale_start", "multiple", "%s has %d trigger_finale entities; not fixing this map", map, count);
		return;
	}

	g_FinaleStart_hAcceptInput.HookEntity(Hook_Pre, entity, FinaleStart_AcceptInputPre);
	g_FinaleStart_hAcceptInput.HookEntity(Hook_Post, entity, FinaleStart_AcceptInputPost);
	HookSingleEntityOutput(entity, "FinaleStart", FinaleStart_OnFinaleStart);
}

static MRESReturn FinaleStart_AcceptInputPre(int pThis, DHookReturn hReturn, DHookParam hParams)
{
	if (g_FinaleStart_bFinaleStarted)
	{
		return MRES_Ignored;
	}

	char inputName[17];
	hParams.GetString(1, inputName, sizeof(inputName));
	if (StrEqual(inputName, "ForceFinaleStart"))
	{
		FinaleStart_SetAllNavAreasFinale();
		RequestFrame(FinaleStart_Frame_RestoreNavAreas); // in case another plugin blocks the input
	}
	return MRES_Ignored;
}

static MRESReturn FinaleStart_AcceptInputPost(int pThis, DHookReturn hReturn, DHookParam hParams)
{
	char inputName[17];
	hParams.GetString(1, inputName, sizeof(inputName));
	if (StrEqual(inputName, "ForceFinaleStart"))
	{
		FinaleStart_RestoreNavAreas();
	}
	return MRES_Ignored;
}

static void FinaleStart_Frame_RestoreNavAreas()
{
	FinaleStart_RestoreNavAreas();
}

static void FinaleStart_SetAllNavAreasFinale()
{
	ArrayList areas = new ArrayList();
	L4D_GetAllNavAreas(areas);
	g_FinaleStart_aAreasWithoutFinale.Clear();
	for (int i = 0; i < areas.Length; i++)
	{
		Address area = areas.Get(i);
		int attributes = L4D_GetNavArea_SpawnAttributes(area);
		if (!(attributes & FINALESTART_NAV_FINALE))
		{
			g_FinaleStart_aAreasWithoutFinale.Push(area);
			L4D_SetNavArea_SpawnAttributes(area, attributes | FINALESTART_NAV_FINALE);
		}
	}
	delete areas;
}

static void FinaleStart_RestoreNavAreas()
{
	for (int i = 0; i < g_FinaleStart_aAreasWithoutFinale.Length; i++)
	{
		Address area = g_FinaleStart_aAreasWithoutFinale.Get(i);
		L4D_SetNavArea_SpawnAttributes(area, L4D_GetNavArea_SpawnAttributes(area) & ~FINALESTART_NAV_FINALE);
	}
	g_FinaleStart_aAreasWithoutFinale.Clear();
}
