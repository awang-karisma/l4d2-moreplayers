/*
 * Module character_mixed: maps that use both survivor sets (The Passing's L4D1 NPC
 * survivors, intro cutscenes, "!bill"-style entity names) look characters up in an
 * order that breaks once characters are duplicated: NPC survivors don't spawn,
 * cutscenes don't play, scripts teleport the wrong survivor. Make the lookups prefer
 * the right team and accept a character's counterpart from the other set.
 *
 * Upstream: [L4D2] Fix Mixed Characters 1.7.1 by Forgetest
 *           https://github.com/Target5150/MoYu_Server_Stupid_Plugins/tree/master/The%20Last%20Stand/l4d2_fix_character_mixed
 * License:  GPL-3.0 (Target5150/MoYu_Server_Stupid_Plugins)
 *
 * Changes from upstream:
 *   - GameDataWrapper (@Forgetest/gamedatawrapper.inc, SetFailState on any missing
 *     key) replaced by core/gamedata.sp and core/detour.sp: a missing key makes this
 *     module unavailable.
 *   - Detour entries renamed l4d2_fix_character_mixed:: -> l4d2mp::. The
 *     GetPlayerByCharacter entry is shared with module defib.
 *   - The commented-out Teleport/ReleaseFromSurvivorPosition detours and the unused
 *     KeyValues::SetInt aren't carried over; DEBUG messages removed.
 *   - The mission KeyValues come from Left4DHooks (L4D_GetPointer(POINTER_MISSIONINFO))
 *     instead of a CTerrorGameRules::GetMissionInfo SDKCall; "survivor_set" is still
 *     read with KeyValues::GetInt (L4D2_GetSurvivorSetMap can't be called during map
 *     load) and cached per map.
 *   - Functions and globals prefixed CharacterMixed_.
 */

#define CHARACTERMIXED_MAX_CHARACTERS 8

static const char g_CharacterMixed_sModels[][] = {
	"models/survivors/survivor_gambler.mdl",
	"models/survivors/survivor_producer.mdl",
	"models/survivors/survivor_coach.mdl",
	"models/survivors/survivor_mechanic.mdl",
	"models/survivors/survivor_namvet.mdl",
	"models/survivors/survivor_teenangst.mdl",
	"models/survivors/survivor_biker.mdl",
	"models/survivors/survivor_manager.mdl"
};

static const char g_CharacterMixed_sNames[CHARACTERMIXED_MAX_CHARACTERS][] = {
	"Nick", "Rochelle", "Coach", "Ellis", "Bill", "Zoey", "Francis", "Louis"
};

static Handle g_CharacterMixed_hKVGetInt;
static DynamicDetour g_CharacterMixed_hInputSpawnSurvivor;
static DynamicDetour g_CharacterMixed_hGetPlayerByCharacter;
static DynamicDetour g_CharacterMixed_hGetCharacterDisplayName;
static DynamicDetour g_CharacterMixed_hFindEntityByName;
static DynamicDetour g_CharacterMixed_hOnForceSurvivorPositions;

static int g_CharacterMixed_iOrigSurvivorSet;
static bool g_CharacterMixed_bSpawnSurvivor;
static bool g_CharacterMixed_bForceSurvivorPositions;

bool CharacterMixed_Setup(GameData gd, char[] error, int maxlen)
{
	if (!MP_GD_StartSDKCall(gd, SDKCall_Raw, SDKConf_Signature, "KeyValues::GetInt", error, maxlen))
	{
		return false;
	}
	PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
	PrepSDKCall_AddParameter(SDKType_PlainOldData, SDKPass_Plain);
	PrepSDKCall_SetReturnInfo(SDKType_PlainOldData, SDKPass_Plain);
	g_CharacterMixed_hKVGetInt = EndPrepSDKCall();

	if (g_CharacterMixed_hKVGetInt == null)
	{
		strcopy(error, maxlen, "could not create the KeyValues::GetInt SDKCall");
		return false;
	}

	return MP_Detour_Setup(gd, "l4d2mp::CL4D1SurvivorSpawn::InputSpawnSurvivor", g_CharacterMixed_hInputSpawnSurvivor, error, maxlen)
		&& MP_Detour_Setup(gd, "l4d2mp::CTerrorPlayer::GetPlayerByCharacter", g_CharacterMixed_hGetPlayerByCharacter, error, maxlen)
		&& MP_Detour_Setup(gd, "l4d2mp::CTerrorPlayer::GetCharacterDisplayName", g_CharacterMixed_hGetCharacterDisplayName, error, maxlen)
		&& MP_Detour_Setup(gd, "l4d2mp::CGlobalEntityList::FindEntityByName", g_CharacterMixed_hFindEntityByName, error, maxlen)
		&& MP_Detour_Setup(gd, "l4d2mp::CDirector::OnForceSurvivorPositions", g_CharacterMixed_hOnForceSurvivorPositions, error, maxlen);
}

bool CharacterMixed_Enable(char[] error, int maxlen)
{
	return MP_Detour_Enable(g_CharacterMixed_hInputSpawnSurvivor, Hook_Pre, CharacterMixed_InputSpawnSurvivor, error, maxlen)
		&& MP_Detour_Enable(g_CharacterMixed_hInputSpawnSurvivor, Hook_Post, CharacterMixed_InputSpawnSurvivorPost, error, maxlen)
		&& MP_Detour_Enable(g_CharacterMixed_hGetPlayerByCharacter, Hook_Pre, CharacterMixed_GetPlayerByCharacter, error, maxlen)
		&& MP_Detour_Enable(g_CharacterMixed_hGetCharacterDisplayName, Hook_Pre, CharacterMixed_GetCharacterDisplayName, error, maxlen)
		&& MP_Detour_Enable(g_CharacterMixed_hFindEntityByName, Hook_Pre, CharacterMixed_FindEntityByName, error, maxlen)
		&& MP_Detour_Enable(g_CharacterMixed_hOnForceSurvivorPositions, Hook_Pre, CharacterMixed_OnForceSurvivorPositions, error, maxlen)
		&& MP_Detour_Enable(g_CharacterMixed_hOnForceSurvivorPositions, Hook_Post, CharacterMixed_OnForceSurvivorPositionsPost, error, maxlen);
}

void CharacterMixed_OnMapEnd()
{
	g_CharacterMixed_iOrigSurvivorSet = 0;
}

// 1 = L4D1 set, 2 = L4D2 set (mission file "survivor_set"), 0 = unknown yet.
static int CharacterMixed_GetMissionSurvivorSet()
{
	if (g_CharacterMixed_iOrigSurvivorSet == 0)
	{
		Address pKV = L4D_GetPointer(POINTER_MISSIONINFO);
		if (pKV != Address_Null)
		{
			g_CharacterMixed_iOrigSurvivorSet = SDKCall(g_CharacterMixed_hKVGetInt, pKV, "survivor_set", 2);
		}
	}
	return g_CharacterMixed_iOrigSurvivorSet;
}

static int CharacterMixed_GetCharacter(int client)
{
	return GetEntProp(client, Prop_Send, "m_survivorCharacter");
}

// "!bill", "!nick", ... in map logic.
static MRESReturn CharacterMixed_FindEntityByName(DHookReturn hReturn, DHookParam hParams)
{
	if (hParams.IsNull(2))
	{
		return MRES_Ignored;
	}

	char name[16];
	hParams.GetString(2, name, sizeof(name));
	if (name[0] != '!')
	{
		return MRES_Ignored;
	}

	int testCharacter = CharacterMixed_GetCharacterFromName(name[1]);
	if (testCharacter == -1)
	{
		return MRES_Ignored;
	}

	int start = 1;
	if (!hParams.IsNull(1))
	{
		start = hParams.Get(1) + 1;
	}

	if (testCharacter >= 4 && CharacterMixed_GetMissionSurvivorSet() == 2)
	{
		// An L4D1 character on an L4D2 map: only the team 4 (NPC) bots.
		for (int i = start; i <= MaxClients; ++i)
		{
			if (IsClientInGame(i) && GetClientTeam(i) == 4 && IsFakeClient(i) && CharacterMixed_GetCharacter(i) == testCharacter)
			{
				hReturn.Value = i;
				return MRES_Supercede;
			}
		}
	}
	else
	{
		// Any survivor with the character or its counterpart.
		for (int i = start; i <= MaxClients; ++i)
		{
			if (IsClientInGame(i) && GetClientTeam(i) == 2
				&& (CharacterMixed_GetCharacter(i) == testCharacter || CharacterMixed_GetCharacter(i) == CharacterMixed_ConvertCharacter(testCharacter)))
			{
				hReturn.Value = i;
				return MRES_Supercede;
			}
		}
	}

	hReturn.Value = -1;
	return MRES_Supercede;
}

static MRESReturn CharacterMixed_InputSpawnSurvivor(int entity, DHookParam hParams)
{
	g_CharacterMixed_bSpawnSurvivor = true;
	return MRES_Ignored;
}

static MRESReturn CharacterMixed_InputSpawnSurvivorPost(int entity, DHookParam hParams)
{
	g_CharacterMixed_bSpawnSurvivor = false;
	return MRES_Ignored;
}

// info_l4d1_survivor_spawn can't spawn team 4 bots when survivors already use
// those characters: return the team 4 bot instead.
static MRESReturn CharacterMixed_GetPlayerByCharacter(DHookReturn hReturn, DHookParam hParams)
{
	if (!g_CharacterMixed_bSpawnSurvivor || CharacterMixed_GetMissionSurvivorSet() != 2)
	{
		return MRES_Ignored;
	}

	// Upstream's range check here (character < 0 && character >= 8) can never be
	// true, so it isn't ported; the loop is safe for any value.
	int character = hParams.Get(1);

	for (int i = 1; i <= MaxClients; ++i)
	{
		if (IsClientInGame(i) && GetClientTeam(i) == 4 && IsFakeClient(i) && CharacterMixed_GetCharacter(i) == character)
		{
			hReturn.Value = i;
			return MRES_Supercede;
		}
	}
	hReturn.Value = -1;
	return MRES_Supercede;
}

static MRESReturn CharacterMixed_OnForceSurvivorPositions(DHookParam hParams)
{
	g_CharacterMixed_bForceSurvivorPositions = true;
	return MRES_Ignored;
}

static MRESReturn CharacterMixed_OnForceSurvivorPositionsPost(DHookParam hParams)
{
	g_CharacterMixed_bForceSurvivorPositions = false;
	return MRES_Ignored;
}

// Intro cutscenes look survivors up by display name: give characters from the
// other set their counterpart's name while positions are forced.
static MRESReturn CharacterMixed_GetCharacterDisplayName(int client, DHookReturn hReturn)
{
	if (!g_CharacterMixed_bForceSurvivorPositions || GetClientTeam(client) != 2)
	{
		return MRES_Ignored;
	}

	int character = CharacterMixed_GetCharacter(client);
	if (character >= CHARACTERMIXED_MAX_CHARACTERS)
	{
		character = CharacterMixed_GetCharacterFromModel(client);
	}
	if (character == -1)
	{
		character = 4; // assume Bill
	}

	int set = CharacterMixed_GetMissionSurvivorSet();
	if ((set == 1 && character < 4) || (set == 2 && character >= 4))
	{
		character = CharacterMixed_ConvertCharacter(character);
	}

	hReturn.SetString(g_CharacterMixed_sNames[character]);
	return MRES_Supercede;
}

static int CharacterMixed_GetCharacterFromModel(int client)
{
	char model[PLATFORM_MAX_PATH];
	GetEntPropString(client, Prop_Data, "m_ModelName", model, sizeof(model));
	for (int i = 0; i < sizeof(g_CharacterMixed_sModels); i++)
	{
		if (!strcmp(model, g_CharacterMixed_sModels[i]))
		{
			return i;
		}
	}
	return -1;
}

static int CharacterMixed_GetCharacterFromName(const char[] name)
{
	for (int i = 0; i < sizeof(g_CharacterMixed_sNames); i++)
	{
		if (!strcmp(name, g_CharacterMixed_sNames[i], false))
		{
			return i;
		}
	}
	return -1;
}

// Counterpart in the other set: Nick<->Bill, Rochelle<->Zoey, Coach<->Louis, Ellis<->Francis.
static int CharacterMixed_ConvertCharacter(int character)
{
	switch (character)
	{
		case 0: return 4;
		case 1: return 5;
		case 2: return 7;
		case 3: return 6;
		case 4: return 0;
		case 5: return 1;
		case 6: return 3;
		case 7: return 2;
	}
	return character;
}
