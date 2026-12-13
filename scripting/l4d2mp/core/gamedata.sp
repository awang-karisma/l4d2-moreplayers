/*
 * core/gamedata.sp: loads gamedata/l4d2_moreplayers.txt and wraps lookups so a
 * missing or broken key makes only the calling module unavailable.
 *
 * Every helper returns false and writes the failing key into `error`; none of
 * them calls SetFailState. Replaces Forgetest's gamedatawrapper.inc (MoYu_Server_
 * Stupid_Plugins, GPL-3.0), which l4d2_fix_character_mixed and
 * l4d_full_slot_bot_replace_fix use upstream.
 *
 * tools/check_gamedata.py finds keys by the string literal passed as the second
 * argument of these helpers, so always pass the key as a literal.
 */

#define MP_GAMEDATA_FILE "l4d2_moreplayers"

GameData MP_GD_Load()
{
	// new GameData() returns null (it doesn't throw) when the file is missing or
	// unreadable. Modules then go unavailable with "gamedata file not loaded".
	GameData gd = new GameData(MP_GAMEDATA_FILE);
	if (gd == null)
	{
		MP_LogError("core", "Could not load gamedata/%s.txt; every module that needs it is unavailable", MP_GAMEDATA_FILE);
	}
	return gd;
}

static bool MP_GD_Missing(GameData gd, char[] error, int maxlen)
{
	if (gd == null)
	{
		strcopy(error, maxlen, "gamedata file " ... MP_GAMEDATA_FILE ... ".txt not loaded");
		return true;
	}
	return false;
}

stock bool MP_GD_GetOffset(GameData gd, const char[] key, int &value, char[] error, int maxlen)
{
	if (MP_GD_Missing(gd, error, maxlen))
	{
		return false;
	}

	value = gd.GetOffset(key);
	if (value == -1)
	{
		FormatEx(error, maxlen, "offset \"%s\" not found", key);
		return false;
	}
	return true;
}

stock bool MP_GD_GetAddress(GameData gd, const char[] key, Address &value, char[] error, int maxlen)
{
	if (MP_GD_Missing(gd, error, maxlen))
	{
		return false;
	}

	value = gd.GetAddress(key);
	if (value == Address_Null)
	{
		FormatEx(error, maxlen, "address \"%s\" not found", key);
		return false;
	}
	return true;
}

stock bool MP_GD_GetMemSig(GameData gd, const char[] key, Address &value, char[] error, int maxlen)
{
	if (MP_GD_Missing(gd, error, maxlen))
	{
		return false;
	}

	value = gd.GetMemSig(key);
	if (value == Address_Null)
	{
		FormatEx(error, maxlen, "signature \"%s\" not found", key);
		return false;
	}
	return true;
}

stock bool MP_GD_GetKeyValue(GameData gd, const char[] key, char[] buffer, int size, char[] error, int maxlen)
{
	if (MP_GD_Missing(gd, error, maxlen))
	{
		return false;
	}

	if (!gd.GetKeyValue(key, buffer, size) || buffer[0] == '\0')
	{
		FormatEx(error, maxlen, "key \"%s\" not found", key);
		return false;
	}
	return true;
}

// StartPrepSDKCall + PrepSDKCall_SetFromConf in one step. On success the caller
// continues with PrepSDKCall_AddParameter/SetReturnInfo and EndPrepSDKCall.
stock bool MP_GD_StartSDKCall(GameData gd, SDKCallType type, SDKFuncConfSource source, const char[] key, char[] error, int maxlen)
{
	if (MP_GD_Missing(gd, error, maxlen))
	{
		return false;
	}

	StartPrepSDKCall(type);
	if (!PrepSDKCall_SetFromConf(gd, source, key))
	{
		FormatEx(error, maxlen, "%s \"%s\" not found", source == SDKConf_Signature ? "signature" : (source == SDKConf_Virtual ? "virtual offset" : "address"), key);
		return false;
	}
	return true;
}
