/*
 * core/patch.sp: verified memory patches with restore. Replaces Source Scramble's
 * MemoryPatch and the raw StoreToAddress calls of the upstream plugins.
 *
 * A patch is four gamedata Keys (see gamedata/l4d2_moreplayers.txt):
 *   patch:<module>:<name>:sig     signature the patch site is relative to
 *   patch:<module>:<name>:offset  byte offset from the signature (decimal or 0x hex)
 *   patch:<module>:<name>:verify  bytes expected there now; "??" = any byte
 *   patch:<module>:<name>:patch   replacement bytes; "??" = set by the module with
 *                                 MP_Patch_SetByte before MP_Patch_Apply
 *
 * Usage:
 *   Setup:  int id = MP_Patch_Setup(gd, "<module>:<name>", error, maxlen);  // -1 = unavailable
 *   Enable: MP_Patch_Apply(id, error, maxlen)
 *   A patch needed only around one call: MP_Patch_Apply before it, MP_Patch_Revert after.
 *
 * Rules:
 *   - Nothing is written unless the current bytes match verify, checked in Setup
 *     and again right before writing.
 *   - If the site already holds our replacement bytes, another plugin applied the
 *     same patch: Setup reports it to the conflict guard, which blocks the plugin.
 *     Patches are checked again in OnAllPluginsLoaded (MP_Patch_RecheckAll), after
 *     plugins that load after us have patched.
 *   - MP_Patch_RestoreAll in OnPluginEnd writes the original bytes back, unless
 *     something else has changed the site since.
 */

#define MP_PATCH_MAX       16
#define MP_PATCH_MAX_BYTES 32
#define MP_PATCH_ANY       -1  // "??"

enum struct MP_PatchInfo
{
	char name[64];
	Address addr;
	int len;
	int verify[MP_PATCH_MAX_BYTES];   // MP_PATCH_ANY = don't care
	int bytes[MP_PATCH_MAX_BYTES];    // MP_PATCH_ANY = not set yet
	int original[MP_PATCH_MAX_BYTES];
	bool applied;
}

static MP_PatchInfo g_MP_Patches[MP_PATCH_MAX];
static int g_MP_PatchCount;

// "E8 ?? 0F" -> {0xE8, MP_PATCH_ANY, 0x0F}. Returns the count, or -1 if malformed.
static int MP_Patch_ParseBytes(const char[] text, int[] out, int maxlen)
{
	char parts[MP_PATCH_MAX_BYTES + 1][4];
	int count = ExplodeString(text, " ", parts, sizeof(parts), sizeof(parts[]));
	int len = 0;
	for (int i = 0; i < count; i++)
	{
		if (parts[i][0] == '\0')
		{
			continue; // double spaces
		}
		if (len >= maxlen || strlen(parts[i]) != 2)
		{
			return -1;
		}
		if (StrEqual(parts[i], "??"))
		{
			out[len++] = MP_PATCH_ANY;
			continue;
		}
		int value;
		if (StringToIntEx(parts[i], value, 16) != 2)
		{
			return -1;
		}
		out[len++] = value;
	}
	return len;
}

static int MP_Patch_ReadByte(Address addr, int i)
{
	return LoadFromAddress(addr + view_as<Address>(i), NumberType_Int8) & 0xFF;
}

static bool MP_Patch_Matches(int index, const int[] expected)
{
	for (int i = 0; i < g_MP_Patches[index].len; i++)
	{
		if (expected[i] != MP_PATCH_ANY && MP_Patch_ReadByte(g_MP_Patches[index].addr, i) != expected[i])
		{
			return false;
		}
	}
	return true;
}

static void MP_Patch_FormatCurrent(int index, char[] buffer, int maxlen)
{
	buffer[0] = '\0';
	for (int i = 0; i < g_MP_Patches[index].len; i++)
	{
		Format(buffer, maxlen, "%s%s%02X", buffer, i > 0 ? " " : "", MP_Patch_ReadByte(g_MP_Patches[index].addr, i));
	}
}

// Another plugin already applied this patch: every fixed replacement byte is in
// place, and the site doesn't also match verify (a no-op patch never counts).
static bool MP_Patch_IsPrepatched(int index)
{
	return !MP_Patch_Matches(index, g_MP_Patches[index].verify) && MP_Patch_Matches(index, g_MP_Patches[index].bytes);
}

stock int MP_Patch_Setup(GameData gd, const char[] name, char[] error, int maxlen)
{
	if (gd == null)
	{
		strcopy(error, maxlen, "gamedata file " ... MP_GAMEDATA_FILE ... ".txt not loaded");
		return -1;
	}
	if (g_MP_PatchCount >= MP_PATCH_MAX)
	{
		FormatEx(error, maxlen, "patch %s: more than %d patches (raise MP_PATCH_MAX)", name, MP_PATCH_MAX);
		return -1;
	}

	char key[128], sig[128], offsetText[32], verifyText[160], patchText[160];
	static const char parts[][] = { "sig", "offset", "verify", "patch" };
	for (int p = 0; p < sizeof(parts); p++)
	{
		FormatEx(key, sizeof(key), "patch:%s:%s", name, parts[p]);
		char value[160];
		if (!gd.GetKeyValue(key, value, sizeof(value)) || value[0] == '\0')
		{
			FormatEx(error, maxlen, "key \"%s\" not found", key);
			return -1;
		}
		switch (p)
		{
			case 0: strcopy(sig, sizeof(sig), value);
			case 1: strcopy(offsetText, sizeof(offsetText), value);
			case 2: strcopy(verifyText, sizeof(verifyText), value);
			case 3: strcopy(patchText, sizeof(patchText), value);
		}
	}

	int index = g_MP_PatchCount;
	strcopy(g_MP_Patches[index].name, sizeof(MP_PatchInfo::name), name);
	g_MP_Patches[index].applied = false;

	int verifyLen = MP_Patch_ParseBytes(verifyText, g_MP_Patches[index].verify, MP_PATCH_MAX_BYTES);
	int patchLen = MP_Patch_ParseBytes(patchText, g_MP_Patches[index].bytes, MP_PATCH_MAX_BYTES);
	if (verifyLen <= 0 || verifyLen != patchLen)
	{
		FormatEx(error, maxlen, "patch %s: malformed verify/patch bytes", name);
		return -1;
	}
	g_MP_Patches[index].len = verifyLen;

	int offset;
	bool hex = offsetText[0] == '0' && (offsetText[1] == 'x' || offsetText[1] == 'X');
	if (StringToIntEx(offsetText[hex ? 2 : 0], offset, hex ? 16 : 10) == 0)
	{
		FormatEx(error, maxlen, "patch %s: offset \"%s\" is not a number", name, offsetText);
		return -1;
	}

	Address base = gd.GetMemSig(sig);
	if (base == Address_Null)
	{
		FormatEx(error, maxlen, "signature \"%s\" not found", sig);
		return -1;
	}
	g_MP_Patches[index].addr = base + view_as<Address>(offset);

	if (MP_Patch_IsPrepatched(index))
	{
		MP_Guard_ReportPrepatched(name);
		FormatEx(error, maxlen, "patch %s is already applied by another plugin", name);
		return -1;
	}

	if (!MP_Patch_Matches(index, g_MP_Patches[index].verify))
	{
		char found[MP_PATCH_MAX_BYTES * 3];
		MP_Patch_FormatCurrent(index, found, sizeof(found));
		FormatEx(error, maxlen, "patch %s: bytes don't match (game update?): expected %s, found %s", name, verifyText, found);
		return -1;
	}

	g_MP_PatchCount++;
	return index;
}

// Fills a "??" replacement byte (e.g. one computed from MaxClients).
stock void MP_Patch_SetByte(int id, int index, int value)
{
	if (id >= 0 && id < g_MP_PatchCount && index >= 0 && index < g_MP_Patches[id].len)
	{
		g_MP_Patches[id].bytes[index] = value & 0xFF;
	}
}

stock bool MP_Patch_Apply(int id, char[] error, int maxlen)
{
	if (id < 0 || id >= g_MP_PatchCount)
	{
		FormatEx(error, maxlen, "patch id %d is not set up (bug)", id);
		return false;
	}
	if (g_MP_Patches[id].applied)
	{
		return true;
	}

	for (int i = 0; i < g_MP_Patches[id].len; i++)
	{
		if (g_MP_Patches[id].bytes[i] == MP_PATCH_ANY)
		{
			FormatEx(error, maxlen, "patch %s: replacement byte %d not set (bug)", g_MP_Patches[id].name, i);
			return false;
		}
	}

	// The site may have changed since Setup (another plugin patched it meanwhile).
	if (!MP_Patch_Matches(id, g_MP_Patches[id].verify))
	{
		char found[MP_PATCH_MAX_BYTES * 3];
		MP_Patch_FormatCurrent(id, found, sizeof(found));
		FormatEx(error, maxlen, "patch %s: bytes changed since start (another plugin?): found %s", g_MP_Patches[id].name, found);
		return false;
	}

	for (int i = 0; i < g_MP_Patches[id].len; i++)
	{
		g_MP_Patches[id].original[i] = MP_Patch_ReadByte(g_MP_Patches[id].addr, i);
	}
	for (int i = 0; i < g_MP_Patches[id].len; i++)
	{
		StoreToAddress(g_MP_Patches[id].addr + view_as<Address>(i), g_MP_Patches[id].bytes[i], NumberType_Int8, true);
	}
	g_MP_Patches[id].applied = true;
	return true;
}

// Writes the original bytes back, for a patch that is switched on only around a
// call (transition_restore). It can be applied again later.
stock void MP_Patch_Revert(int id)
{
	if (id < 0 || id >= g_MP_PatchCount || !g_MP_Patches[id].applied)
	{
		return;
	}
	for (int i = 0; i < g_MP_Patches[id].len; i++)
	{
		StoreToAddress(g_MP_Patches[id].addr + view_as<Address>(i), g_MP_Patches[id].original[i], NumberType_Int8, true);
	}
	g_MP_Patches[id].applied = false;
}

// OnAllPluginsLoaded, before the conflict guard: catch plugins that loaded after us
// and patched a site we set up.
void MP_Patch_RecheckAll()
{
	for (int i = 0; i < g_MP_PatchCount; i++)
	{
		if (!g_MP_Patches[i].applied && MP_Patch_IsPrepatched(i))
		{
			MP_Guard_ReportPrepatched(g_MP_Patches[i].name);
		}
	}
}

// OnPluginEnd: the only undo path in the plugin.
void MP_Patch_RestoreAll()
{
	for (int i = 0; i < g_MP_PatchCount; i++)
	{
		if (!g_MP_Patches[i].applied)
		{
			continue;
		}

		if (!MP_Patch_Matches(i, g_MP_Patches[i].bytes))
		{
			MP_LogError("core", "patch %s: site changed by something else; not restored", g_MP_Patches[i].name);
			continue;
		}

		for (int b = 0; b < g_MP_Patches[i].len; b++)
		{
			StoreToAddress(g_MP_Patches[i].addr + view_as<Address>(b), g_MP_Patches[i].original[b], NumberType_Int8, true);
		}
		g_MP_Patches[i].applied = false;
	}
}

stock int MP_Patch_CountApplied()
{
	int count = 0;
	for (int i = 0; i < g_MP_PatchCount; i++)
	{
		if (g_MP_Patches[i].applied)
		{
			count++;
		}
	}
	return count;
}
