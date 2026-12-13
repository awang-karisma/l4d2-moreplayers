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
 *   bool <Id>_Enable(char[] error, int maxlen)
 *       Start working: enable detours, apply patches, hook events. Runs at most
 *       once per plugin lifetime. There is no Disable. Return false with a reason
 *       if something that only fails at this point (enabling a detour) fails; the
 *       module is then reported unavailable.
 *
 * SourceMod forwards (map start, client connect, ...) reach modules through the
 * Modules_On* dispatchers at the bottom, only while the module is active.
 *
 * States are decided once, in Modules_EnableAll, from the frozen configuration.
 */

enum ModuleId
{
	// In enable order: a module's dependencies come before it.
	Module_Slots,
	Module_Lobby,
	Module_AfkDeadbot,
	Module_SurvivorAfk,
	Module_SurvivorIdentity,
	Module_FullSlotReplace,
	Module_CommandBuffer,
	Module_LadderPatch,
	Module_InputKill,
	Module_TransitionRestore,
	Module_Defib,
	Module_UpgradePack,
	Module_ChargerCollision,
	Module_WitchTarget,
	Module_RescueVehicle,
	Module_TriggerFlow,
	Module_VocalizeModel,
	Module_FinaleStart,
	Module_Changelevel,
	Module_TransitionInfo,
	Module_CharacterMixed,
	Module_MapTank,
	Module_TargetReplace,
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

	Modules_Register(Module_Slots, "slots", "l4dmultislots 7.4 + l4d_CreateSurvivorBot 1.0h");
	Modules_Register(Module_Lobby, "lobby", "l4d_unreservelobby 1.7h");
	Modules_Register(Module_AfkDeadbot, "afk_deadbot", "l4dafkfix_deadbot 1.0h");
	Modules_Register(Module_SurvivorAfk, "survivor_afk", "Survivor AFK Fix 1.0.4");
	Modules_Register(Module_SurvivorIdentity, "survivor_identity", "Survivor Identity Fix 1.7b");
	Modules_Register(Module_FullSlotReplace, "full_slot_replace", "l4d_full_slot_bot_replace_fix 1.1h");
	Modules_Register(Module_CommandBuffer, "command_buffer", "command_buffer 2.11");
	Modules_Register(Module_LadderPatch, "ladder_patch", "l4d2_ladder_patch 1.1");
	Modules_Register(Module_InputKill, "inputkill", "l4d2_client_inputkill_prevention 1.0");
	Modules_Register(Module_TransitionRestore, "transition_restore", "transition_restore_fix 1.2.5");
	Modules_Register(Module_Defib, "defib", "Defib_Fix 2.0.1");
	Modules_Register(Module_UpgradePack, "upgrade_pack", "l4d_both_fixUpgradePack 1.0h");
	Modules_Register(Module_ChargerCollision, "charger_collision", "Charger_Collision_patch 2.0.1");
	Modules_Register(Module_WitchTarget, "witch_target", "Witch_Target_patch 1.4");
	Modules_Register(Module_RescueVehicle, "rescue_vehicle", "l4d2_rescue_vehicle_multi 1.2h");
	Modules_Register(Module_TriggerFlow, "trigger_flow", "l4d2_trigger_flow_fix 1.0h");
	Modules_Register(Module_VocalizeModel, "vocalize_model", "l4d2_vocalizebasedmodel 1.0h");
	Modules_Register(Module_FinaleStart, "finale_start", "l4d_forcefinalestart_fix 1.0");
	Modules_Register(Module_Changelevel, "changelevel", "l4d2_fix_changelevel 1.3");
	Modules_Register(Module_TransitionInfo, "transition_info", "l4d2_transition_info_fix 1.0.2", Module_Changelevel);
	Modules_Register(Module_CharacterMixed, "character_mixed", "l4d2_fix_character_mixed 1.7.1");
	Modules_Register(Module_MapTank, "map_tank", "l4d2_maptankfix 1.6 + spawn_infected_nolimit 1.6h");
	Modules_Register(Module_TargetReplace, "target_replace", "l4d_fix_target_replace 1.3", MODULE_NONE, MODFLAG_NEEDS_ACTIONS);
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

		char error[128];
		if (Modules_CallEnable(view_as<ModuleId>(i), error, sizeof(error)))
		{
			g_Modules[i].state = Module_Active;
		}
		else
		{
			g_Modules[i].state = Module_Unavailable;
			strcopy(g_Modules[i].reason, sizeof(ModuleInfo::reason), error);
			MP_LogError(g_Modules[i].id, "unavailable: %s", error);
		}
	}
}

// Startup log summary: "22 of 23 modules active; disabled: a; unavailable: b, c".
void Modules_FormatSummary(char[] buffer, int maxlen)
{
	int active = 0;
	char disabled[256], unavailable[256];
	for (int i = 0; i < g_Modules_Count; i++)
	{
		switch (g_Modules[i].state)
		{
			case Module_Active: active++;
			case Module_Disabled: Modules_AppendId(disabled, sizeof(disabled), g_Modules[i].id);
			case Module_Unavailable: Modules_AppendId(unavailable, sizeof(unavailable), g_Modules[i].id);
		}
	}

	FormatEx(buffer, maxlen, "%d of %d modules active", active, g_Modules_Count);
	if (disabled[0] != '\0')
	{
		Format(buffer, maxlen, "%s; disabled: %s", buffer, disabled);
	}
	if (unavailable[0] != '\0')
	{
		Format(buffer, maxlen, "%s; unavailable: %s (see sm_l4d2mp_status)", buffer, unavailable);
	}
}

static void Modules_AppendId(char[] list, int maxlen, const char[] id)
{
	if (list[0] != '\0')
	{
		StrCat(list, maxlen, ", ");
	}
	StrCat(list, maxlen, id);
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
	switch (module)
	{
		case Module_Slots: return Slots_Setup(gd, error, maxlen);
		case Module_Lobby: return Lobby_Setup(gd, error, maxlen);
		case Module_AfkDeadbot: return AfkDeadbot_Setup(gd, error, maxlen);
		case Module_SurvivorAfk: return SurvivorAfk_Setup(gd, error, maxlen);
		case Module_SurvivorIdentity: return SurvivorIdentity_Setup(gd, error, maxlen);
		case Module_FullSlotReplace: return FullSlotReplace_Setup(gd, error, maxlen);
		case Module_CommandBuffer: return CommandBuffer_Setup(gd, error, maxlen);
		case Module_LadderPatch: return LadderPatch_Setup(gd, error, maxlen);
		case Module_InputKill: return InputKill_Setup(gd, error, maxlen);
		case Module_TransitionRestore: return TransitionRestore_Setup(gd, error, maxlen);
		case Module_Defib: return Defib_Setup(gd, error, maxlen);
		case Module_UpgradePack: return UpgradePack_Setup(gd, error, maxlen);
		case Module_ChargerCollision: return ChargerCollision_Setup(gd, error, maxlen);
		case Module_WitchTarget: return WitchTarget_Setup(gd, error, maxlen);
		case Module_RescueVehicle: return RescueVehicle_Setup(gd, error, maxlen);
		case Module_TriggerFlow: return TriggerFlow_Setup(gd, error, maxlen);
		case Module_VocalizeModel: return VocalizeModel_Setup(gd, error, maxlen);
		case Module_FinaleStart: return FinaleStart_Setup(gd, error, maxlen);
		case Module_Changelevel: return Changelevel_Setup(gd, error, maxlen);
		case Module_TransitionInfo: return TransitionInfo_Setup(gd, error, maxlen);
		case Module_CharacterMixed: return CharacterMixed_Setup(gd, error, maxlen);
		case Module_MapTank: return MapTank_Setup(gd, error, maxlen);
		case Module_TargetReplace: return TargetReplace_Setup(gd, error, maxlen);
		default:
		{
			FormatEx(error, maxlen, "no setup handler for module index %d (bug)", view_as<int>(module));
		}
	}
	return false;
}

static bool Modules_CallEnable(ModuleId module, char[] error, int maxlen)
{
	switch (module)
	{
		case Module_Slots: return Slots_Enable(error, maxlen);
		case Module_Lobby: return Lobby_Enable(error, maxlen);
		case Module_AfkDeadbot: return AfkDeadbot_Enable(error, maxlen);
		case Module_SurvivorAfk: return SurvivorAfk_Enable(error, maxlen);
		case Module_SurvivorIdentity: return SurvivorIdentity_Enable(error, maxlen);
		case Module_FullSlotReplace: return FullSlotReplace_Enable(error, maxlen);
		case Module_CommandBuffer: return CommandBuffer_Enable(error, maxlen);
		case Module_LadderPatch: return LadderPatch_Enable(error, maxlen);
		case Module_InputKill: return InputKill_Enable(error, maxlen);
		case Module_TransitionRestore: return TransitionRestore_Enable(error, maxlen);
		case Module_Defib: return Defib_Enable(error, maxlen);
		case Module_UpgradePack: return UpgradePack_Enable(error, maxlen);
		case Module_ChargerCollision: return ChargerCollision_Enable(error, maxlen);
		case Module_WitchTarget: return WitchTarget_Enable(error, maxlen);
		case Module_RescueVehicle: return RescueVehicle_Enable(error, maxlen);
		case Module_TriggerFlow: return TriggerFlow_Enable(error, maxlen);
		case Module_VocalizeModel: return VocalizeModel_Enable(error, maxlen);
		case Module_FinaleStart: return FinaleStart_Enable(error, maxlen);
		case Module_Changelevel: return Changelevel_Enable(error, maxlen);
		case Module_TransitionInfo: return TransitionInfo_Enable(error, maxlen);
		case Module_CharacterMixed: return CharacterMixed_Enable(error, maxlen);
		case Module_MapTank: return MapTank_Enable(error, maxlen);
		case Module_TargetReplace: return TargetReplace_Enable(error, maxlen);
		default:
		{
			FormatEx(error, maxlen, "no enable handler for module index %d (bug)", view_as<int>(module));
		}
	}
	return false;
}

// ----------------------------------------------------------------------------- forwards
// Called from the entry file's SourceMod forwards; each reaches active modules only.

void Modules_OnMapStart()
{
	if (MP_IsModuleActive(Module_Slots)) Slots_OnMapStart();
	if (MP_IsModuleActive(Module_UpgradePack)) UpgradePack_OnMapStart();
	if (MP_IsModuleActive(Module_TriggerFlow)) TriggerFlow_OnMapStart();
	if (MP_IsModuleActive(Module_VocalizeModel)) VocalizeModel_OnMapStart();
	if (MP_IsModuleActive(Module_FinaleStart)) FinaleStart_OnMapStart();
	if (MP_IsModuleActive(Module_MapTank)) MapTank_OnMapStart();
}

void Modules_OnMapEnd()
{
	if (MP_IsModuleActive(Module_Slots)) Slots_OnMapEnd();
	if (MP_IsModuleActive(Module_Lobby)) Lobby_OnMapEnd();
	if (MP_IsModuleActive(Module_TransitionInfo)) TransitionInfo_OnMapEnd();
	if (MP_IsModuleActive(Module_CharacterMixed)) CharacterMixed_OnMapEnd();
}

// Every OnConfigsExecuted after the first (the first one enables the modules).
void Modules_OnConfigsExecuted()
{
	if (MP_IsModuleActive(Module_Lobby)) Lobby_OnConfigsExecuted();
}

void Modules_OnClientConnected(int client)
{
	if (MP_IsModuleActive(Module_Lobby)) Lobby_OnClientConnected(client);
}

void Modules_OnClientPostAdminCheck(int client)
{
	if (MP_IsModuleActive(Module_Slots)) Slots_OnClientPostAdminCheck(client);
}

void Modules_OnClientPutInServer(int client)
{
	if (MP_IsModuleActive(Module_ChargerCollision)) ChargerCollision_OnClientPutInServer(client);
	if (MP_IsModuleActive(Module_VocalizeModel)) VocalizeModel_OnClientPutInServer(client);
}

void Modules_OnClientDisconnect(int client)
{
	if (MP_IsModuleActive(Module_Slots)) Slots_OnClientDisconnect(client);
	if (MP_IsModuleActive(Module_UpgradePack)) UpgradePack_OnClientDisconnect(client);
	if (MP_IsModuleActive(Module_VocalizeModel)) VocalizeModel_OnClientDisconnect(client);
}

void Modules_OnEntityCreated(int entity, const char[] classname)
{
	if (MP_IsModuleActive(Module_SurvivorAfk)) SurvivorAfk_OnEntityCreated(entity, classname);
	if (MP_IsModuleActive(Module_InputKill)) InputKill_OnEntityCreated(entity, classname);
	if (MP_IsModuleActive(Module_Defib)) Defib_OnEntityCreated(entity, classname);
	if (MP_IsModuleActive(Module_UpgradePack)) UpgradePack_OnEntityCreated(entity, classname);
	if (MP_IsModuleActive(Module_RescueVehicle)) RescueVehicle_OnEntityCreated(entity, classname);
	if (MP_IsModuleActive(Module_VocalizeModel)) VocalizeModel_OnEntityCreated(entity, classname);
	if (MP_IsModuleActive(Module_FinaleStart)) FinaleStart_OnEntityCreated(entity, classname);
	if (MP_IsModuleActive(Module_MapTank)) MapTank_OnEntityCreated(entity, classname);
}

// Modules are enabled at the first OnConfigsExecuted, after the first map's entities
// and any early clients already exist: run those through the created/put-in-server
// dispatchers once, so per-entity hooks cover the first map too.
void Modules_ReplayExisting()
{
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsClientInGame(client))
		{
			Modules_OnClientPutInServer(client);
		}
	}

	char classname[64];
	int maxEntities = GetMaxEntities();
	for (int entity = MaxClients + 1; entity < maxEntities; entity++)
	{
		if (IsValidEntity(entity) && GetEntityClassname(entity, classname, sizeof(classname)))
		{
			Modules_OnEntityCreated(entity, classname);
		}
	}
}

void Modules_OnEntityDestroyed(int entity)
{
	if (MP_IsModuleActive(Module_Defib)) Defib_OnEntityDestroyed(entity);
	if (MP_IsModuleActive(Module_UpgradePack)) UpgradePack_OnEntityDestroyed(entity);
}

// Runtime state a module set on game objects (not memory patches or cvars, which
// core restores itself), undone only where upstream does it too.
void Modules_OnPluginEnd()
{
	if (MP_IsModuleActive(Module_InputKill)) InputKill_OnPluginEnd();
	if (MP_IsModuleActive(Module_TransitionRestore)) TransitionRestore_OnPluginEnd();
}

// Module status lines beyond "l4d2mp module ..." (sm_l4d2mp_status).
void Modules_PrintExtraStatus(int client)
{
	if (MP_IsModuleActive(Module_Lobby)) Lobby_PrintStatus(client);
}

#include "l4d2mp/slots/slots.sp"
#include "l4d2mp/fixes/lobby.sp"
#include "l4d2mp/fixes/afk_deadbot.sp"
#include "l4d2mp/fixes/survivor_afk.sp"
#include "l4d2mp/fixes/survivor_identity.sp"
#include "l4d2mp/fixes/full_slot_replace.sp"
#include "l4d2mp/fixes/command_buffer.sp"
#include "l4d2mp/fixes/ladder_patch.sp"
#include "l4d2mp/fixes/inputkill.sp"
#include "l4d2mp/fixes/transition_restore.sp"
#include "l4d2mp/fixes/defib.sp"
#include "l4d2mp/fixes/upgrade_pack.sp"
#include "l4d2mp/fixes/charger_collision.sp"
#include "l4d2mp/fixes/witch_target.sp"
#include "l4d2mp/fixes/rescue_vehicle.sp"
#include "l4d2mp/fixes/trigger_flow.sp"
#include "l4d2mp/fixes/vocalize_model.sp"
#include "l4d2mp/fixes/finale_start.sp"
#include "l4d2mp/fixes/changelevel.sp"
#include "l4d2mp/fixes/transition_info.sp"
#include "l4d2mp/fixes/character_mixed.sp"
#include "l4d2mp/fixes/map_tank.sp"
#include "l4d2mp/fixes/target_replace.sp"
