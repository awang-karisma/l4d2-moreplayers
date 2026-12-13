/*
 * core/util.sp: logging and small client helpers shared by every module.
 *
 * Log lines carry the prefix "[l4d2mp/<module>]". Warnings that could repeat
 * (every round, every player) go through MP_LogOncePerMap so the log isn't flooded.
 */

static StringMap g_MP_Util_LoggedThisMap;

void MP_Util_OnMapStart()
{
	if (g_MP_Util_LoggedThisMap == null)
	{
		g_MP_Util_LoggedThisMap = new StringMap();
	}
	g_MP_Util_LoggedThisMap.Clear();
}

stock void MP_Log(const char[] module, const char[] format, any ...)
{
	char buffer[512];
	VFormat(buffer, sizeof(buffer), format, 3);
	LogMessage("[l4d2mp/%s] %s", module, buffer);
}

stock void MP_LogError(const char[] module, const char[] format, any ...)
{
	char buffer[512];
	VFormat(buffer, sizeof(buffer), format, 3);
	LogError("[l4d2mp/%s] %s", module, buffer);
}

// Logs at most once per map for the given key (for example "slots:budget").
stock void MP_LogOncePerMap(const char[] module, const char[] key, const char[] format, any ...)
{
	if (g_MP_Util_LoggedThisMap == null)
	{
		g_MP_Util_LoggedThisMap = new StringMap();
	}

	char fullKey[96];
	FormatEx(fullKey, sizeof(fullKey), "%s:%s", module, key);

	bool dummy;
	if (g_MP_Util_LoggedThisMap.GetValue(fullKey, dummy))
	{
		return;
	}
	g_MP_Util_LoggedThisMap.SetValue(fullKey, true);

	char buffer[512];
	VFormat(buffer, sizeof(buffer), format, 4);
	LogMessage("[l4d2mp/%s] %s", module, buffer);
}

stock bool MP_IsValidClient(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client);
}

stock bool MP_IsSurvivor(int client)
{
	return MP_IsValidClient(client) && GetClientTeam(client) == 2;
}

// Compares dotted numeric versions ("1.99" < "1.100"). Returns <0, 0 or >0.
// Non-numeric suffixes inside a part are ignored ("1.0h" == "1.0").
stock int MP_CompareVersions(const char[] a, const char[] b)
{
	char partsA[4][16], partsB[4][16];
	int countA = ExplodeString(a, ".", partsA, sizeof(partsA), sizeof(partsA[]));
	int countB = ExplodeString(b, ".", partsB, sizeof(partsB), sizeof(partsB[]));
	int count = countA > countB ? countA : countB;

	for (int i = 0; i < count; i++)
	{
		int va = i < countA ? StringToInt(partsA[i]) : 0;
		int vb = i < countB ? StringToInt(partsB[i]) : 0;
		if (va != vb)
		{
			return va < vb ? -1 : 1;
		}
	}
	return 0;
}

// Chat message with color tags, for phrases in l4d2_moreplayers.phrases.txt (which
// can't hold control bytes): {default} \x01, {lightgreen} \x03, {green} \x04, {olive} \x05.
stock void MP_PrintToChat(int client, const char[] format, any ...)
{
	char buffer[254];
	SetGlobalTransTarget(client);
	VFormat(buffer, sizeof(buffer), format, 3);
	ReplaceString(buffer, sizeof(buffer), "{default}", "\x01");
	ReplaceString(buffer, sizeof(buffer), "{lightgreen}", "\x03");
	ReplaceString(buffer, sizeof(buffer), "{green}", "\x04");
	ReplaceString(buffer, sizeof(buffer), "{olive}", "\x05");
	PrintToChat(client, "\x01%s", buffer);
}
