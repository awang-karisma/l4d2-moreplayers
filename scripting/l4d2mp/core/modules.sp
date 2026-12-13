/*
 * core/modules.sp: module registry, setup/enable dispatch and status output.
 *
 * Adding a module (tools/check_gamedata.py checks every step):
 *   1. a ModuleId value below, before Module_Count;
 *   2. one Modules_Register line in Modules_Init (dependencies before dependants);
 *   3. one case in Modules_CallSetup and one in Modules_CallEnable;
 *   4. #include the module file at the bottom of this file;
 *   5. a "replaced" entry in core/conflicts.sp and a row in CREDITS.md.
 *
 * Contract for module <Id>:
 *   bool <Id>_Setup(GameData gd, char[] error, int maxlen)
 *       Resolve every signature, offset, address and detour the module needs.
 *       No hooks, no patches, no side effects. Return false with a reason.
 *   void <Id>_Enable()
 *       Start working: enable detours, apply patches, hook events. Runs at most
 *       once per plugin lifetime. There is no Disable.
 *
 * States are decided once, in Modules_EnableAll, from the frozen configuration.
 */

enum ModuleId
{
	// Module ids go here, in enable order (M1 adds slots, lobby, ...).
	Module_Count
}

#define MODULE_NONE view_as<ModuleId>(-1)
#define MODULE_MAX  32

// Module flags
#define MODFLAG_NEEDS_ACTIONS (1 << 0)  // optional Actions extension (target_replace)

enum ModuleState
{
	Module_Unavailable,
	Module_Disabled,
	Module_Active
}

enum struct ModuleInfo
{
	char id[32];          // "defib": cvar l4d2mp_fix_defib, status line, log prefix
	char upstream[64];    // "Defib Fix 2.0.1", shown in status
	ModuleId dependsOn;   // MODULE_NONE or a module registered earlier
	int flags;
	bool registered;
	bool setupOk;
	ModuleState state;
	char reason[128];     // why it isn't active
}

static ModuleInfo g_Modules[MODULE_MAX];
static bool g_Modules_Enabled;
// A variable, not the constant: spcomp rejects tests on constant expressions under -E.
static int g_Modules_Count = view_as<int>(Module_Count);

void Modules_Init()
{
	if (g_Modules_Count > MODULE_MAX)
	{
		SetFailState("Module_Count %d exceeds MODULE_MAX %d (bug: raise MODULE_MAX)", g_Modules_Count, MODULE_MAX);
	}

	// One line per module, e.g.:
	// Modules_Register(Module_Slots, "slots", "l4dmultislots 7.4");
}

stock void Modules_Register(ModuleId module, const char[] id, const char[] upstream, ModuleId dependsOn = MODULE_NONE, int flags = 0)
{
	int index = view_as<int>(module);
	strcopy(g_Modules[index].id, sizeof(ModuleInfo::id), id);
	strcopy(g_Modules[index].upstream, sizeof(ModuleInfo::upstream), upstream);
	g_Modules[index].dependsOn = dependsOn;
	g_Modules[index].flags = flags;
	g_Modules[index].registered = true;
	g_Modules[index].state = Module_Unavailable;
	strcopy(g_Modules[index].reason, sizeof(ModuleInfo::reason), "not set up");

	char name[64], description[160];
	FormatEx(name, sizeof(name), "l4d2mp_fix_%s", id);
	FormatEx(description, sizeof(description), "Enable module %s (%s). 0 = off.", id, upstream);
	MP_Config_Create(name, "1", description, true, 0.0, true, 1.0);
}

void Modules_SetupAll()
{
	GameData gd = MP_GD_Load();

	for (int i = 0; i < g_Modules_Count; i++)
	{
		if (!g_Modules[i].registered)
		{
			MP_LogError("core", "module index %d has no Modules_Register line (bug)", i);
			continue;
		}

		char error[128];
		if ((g_Modules[i].flags & MODFLAG_NEEDS_ACTIONS) && GetExtensionFileStatus("actions.ext") != 1)
		{
			g_Modules[i].setupOk = false;
			strcopy(g_Modules[i].reason, sizeof(ModuleInfo::reason), "Actions extension not loaded (optional)");
			continue;
		}

		g_Modules[i].setupOk = Modules_CallSetup(view_as<ModuleId>(i), gd, error, sizeof(error));
		if (g_Modules[i].setupOk)
		{
			g_Modules[i].reason[0] = '\0';
		}
		else
		{
			strcopy(g_Modules[i].reason, sizeof(ModuleInfo::reason), error);
			MP_LogError(g_Modules[i].id, "unavailable: %s", error);
		}
	}

	delete gd;
}

void Modules_EnableAll()
{
	if (g_Modules_Enabled)
	{
		return;
	}
	g_Modules_Enabled = true;

	bool master = MP_Config_GetBool("l4d2mp_enable");
	char name[64];

	for (int i = 0; i < g_Modules_Count; i++)
	{
		if (!g_Modules[i].setupOk)
		{
			g_Modules[i].state = Module_Unavailable;
			continue;
		}

		FormatEx(name, sizeof(name), "l4d2mp_fix_%s", g_Modules[i].id);
		if (!master)
		{
			g_Modules[i].state = Module_Disabled;
			strcopy(g_Modules[i].reason, sizeof(ModuleInfo::reason), "l4d2mp_enable 0");
			continue;
		}
		if (!MP_Config_GetBool(name))
		{
			g_Modules[i].state = Module_Disabled;
			FormatEx(g_Modules[i].reason, sizeof(ModuleInfo::reason), "%s 0", name);
			continue;
		}

		ModuleId dep = g_Modules[i].dependsOn;
		if (dep != MODULE_NONE && g_Modules[view_as<int>(dep)].state != Module_Active)
		{
			g_Modules[i].state = Module_Disabled;
			FormatEx(g_Modules[i].reason, sizeof(ModuleInfo::reason), "needs module %s, which is not active", g_Modules[view_as<int>(dep)].id);
			continue;
		}

		g_Modules[i].state = Module_Active;
		Modules_CallEnable(view_as<ModuleId>(i));
	}
}

stock bool MP_IsModuleActive(ModuleId module)
{
	return g_Modules[view_as<int>(module)].state == Module_Active;
}

// sm_l4d2mp_status lines: "l4d2mp module <id> <state> [reason]"
void Modules_PrintStatus(int client)
{
	if (g_Modules_Count == 0)
	{
		ReplyToCommand(client, "l4d2mp modules none");
		return;
	}

	static const char stateNames[][] = { "unavailable", "disabled", "active" };
	for (int i = 0; i < g_Modules_Count; i++)
	{
		// Before the first OnConfigsExecuted nothing has been decided yet.
		char state[16];
		strcopy(state, sizeof(state), g_Modules_Enabled ? stateNames[view_as<int>(g_Modules[i].state)] : (g_Modules[i].setupOk ? "ready" : "unavailable"));

		if (g_Modules[i].reason[0] != '\0')
		{
			ReplyToCommand(client, "l4d2mp module %s %s %s", g_Modules[i].id, state, g_Modules[i].reason);
		}
		else
		{
			ReplyToCommand(client, "l4d2mp module %s %s (%s)", g_Modules[i].id, state, g_Modules[i].upstream);
		}
	}
}

static bool Modules_CallSetup(ModuleId module, GameData gd, char[] error, int maxlen)
{
	#pragma unused gd // until the first module case uses it (M1)

	switch (module)
	{
		// case Module_Slots: return Slots_Setup(gd, error, maxlen);
		default:
		{
			FormatEx(error, maxlen, "no setup handler for module index %d (bug)", view_as<int>(module));
		}
	}
	return false;
}

static void Modules_CallEnable(ModuleId module)
{
	switch (module)
	{
		// case Module_Slots: Slots_Enable();
		default:
		{
			MP_LogError("core", "no enable handler for module index %d (bug)", view_as<int>(module));
		}
	}
}

// Module files (M1 onward):
// #include "l4d2mp/slots/slots.sp"
