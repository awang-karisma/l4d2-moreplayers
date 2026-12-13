/*
 * core/deps.sp: required runtime dependencies, checked once in OnAllPluginsLoaded
 * before any module is enabled. A missing dependency fails the whole plugin with
 * a message saying what to install.
 *
 * - Left4DHooks (Left 4 DHooks Direct, SilverShot): library "left4dhooks", at
 *   least MP_L4DH_MIN_VERSION. That's the version of the vendored
 *   scripting/include/left4dhooks*.inc; raising one means raising the other and
 *   the README requirement in the same commit.
 * - L4DToolZ (lakwsh): a Valve server plugin, detected by the sv_setmax and
 *   sv_maxplayers it registers. Whether each is a cvar or a command doesn't matter.
 */

#define MP_L4DH_MIN_VERSION "1.175"
#define MP_L4DH_LIBRARY     "left4dhooks"
#define MP_L4DH_VERSION_CVAR "left4dhooks_version"

void Deps_Check()
{
	char version[32];

	if (!LibraryExists(MP_L4DH_LIBRARY))
	{
		SetFailState("Left4DHooks is not loaded. Install Left 4 DHooks Direct %s or newer (https://forums.alliedmods.net/showthread.php?t=321696) and restart the server.", MP_L4DH_MIN_VERSION);
	}

	if (!Deps_GetL4DHVersion(version, sizeof(version)))
	{
		SetFailState("Left4DHooks is loaded but its version cvar %s is missing. Install Left 4 DHooks Direct %s or newer and restart the server.", MP_L4DH_VERSION_CVAR, MP_L4DH_MIN_VERSION);
	}

	if (MP_CompareVersions(version, MP_L4DH_MIN_VERSION) < 0)
	{
		SetFailState("Left4DHooks %s is too old; version %s or newer is required. Update it and restart the server.", version, MP_L4DH_MIN_VERSION);
	}

	if (!Deps_IsToolzLoaded())
	{
		SetFailState("L4DToolZ is not loaded (sv_setmax/sv_maxplayers not found). Install l4dtoolz.so and l4dtoolz.vdf into left4dead2/addons/ (https://github.com/lakwsh/l4dtoolz) and restart the server.");
	}
}

static bool Deps_GetL4DHVersion(char[] buffer, int size)
{
	ConVar cvar = FindConVar(MP_L4DH_VERSION_CVAR);
	if (cvar == null)
	{
		return false;
	}
	cvar.GetString(buffer, size);
	return buffer[0] != '\0';
}

static bool Deps_Exists(const char[] name)
{
	return FindConVar(name) != null || CommandExists(name);
}

static bool Deps_IsToolzLoaded()
{
	return Deps_Exists("sv_setmax") && Deps_Exists("sv_maxplayers");
}

// sm_l4d2mp_status lines. Once the plugin is running both checks have passed,
// but report the live state anyway (a dependency can be unloaded by hand).
void Deps_PrintStatus(int client)
{
	char version[32];
	if (LibraryExists(MP_L4DH_LIBRARY) && Deps_GetL4DHVersion(version, sizeof(version)))
	{
		ReplyToCommand(client, "l4d2mp left4dhooks %s version=%s min=%s",
			MP_CompareVersions(version, MP_L4DH_MIN_VERSION) >= 0 ? "ok" : "outdated", version, MP_L4DH_MIN_VERSION);
	}
	else
	{
		ReplyToCommand(client, "l4d2mp left4dhooks missing min=%s", MP_L4DH_MIN_VERSION);
	}

	if (Deps_IsToolzLoaded())
	{
		char maxPlayers[16] = "?";
		ConVar cvar = FindConVar("sv_maxplayers");
		if (cvar != null)
		{
			cvar.GetString(maxPlayers, sizeof(maxPlayers));
		}
		ReplyToCommand(client, "l4d2mp toolz ok maxclients=%d sv_maxplayers=%s", MaxClients, maxPlayers);
	}
	else
	{
		ReplyToCommand(client, "l4d2mp toolz missing maxclients=%d", MaxClients);
	}
}
