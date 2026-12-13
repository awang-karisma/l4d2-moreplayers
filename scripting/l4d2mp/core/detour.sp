/*
 * core/detour.sp: DHooks detours from gamedata, failing softly.
 *
 * Setup:  MP_Detour_Setup(gd, "l4d2mp::Class::Function", detour, error, maxlen)
 *         creates the detour from a "Functions" entry; false + reason if it can't.
 * Enable: MP_Detour_Enable(detour, Hook_Pre, Callback, error, maxlen)
 *         false + reason if DHooks refuses; the module then goes unavailable.
 *
 * Function entries are prefixed "l4d2mp::" so they can't collide with another
 * plugin's gamedata in SourceMod's shared cache. Detours stay enabled until the
 * plugin unloads; DHooks removes them then.
 */

stock bool MP_Detour_Setup(GameData gd, const char[] name, DynamicDetour &detour, char[] error, int maxlen)
{
	if (gd == null)
	{
		strcopy(error, maxlen, "gamedata file " ... MP_GAMEDATA_FILE ... ".txt not loaded");
		return false;
	}

	detour = DynamicDetour.FromConf(gd, name);
	if (detour == null)
	{
		FormatEx(error, maxlen, "detour \"%s\" could not be created (signature not found?)", name);
		return false;
	}
	return true;
}

stock bool MP_Detour_Enable(DynamicDetour detour, HookMode mode, DHookCallback callback, char[] error, int maxlen)
{
	if (detour == null || !detour.Enable(mode, callback))
	{
		FormatEx(error, maxlen, "could not enable %s detour", mode == Hook_Pre ? "pre" : "post");
		return false;
	}
	return true;
}
