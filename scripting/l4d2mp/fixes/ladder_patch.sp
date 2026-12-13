/*
 * Module ladder_patch: server crash in NavLadder::GetPosAtHeight, reached when
 * common infected avoid each other near ladders. NOP out the AvoidNeighbors calls
 * in ChaseVictim::Update and InfectedFlee::Update.
 *
 * Upstream: [L4D2] Ladder Server Crash - Patch Fix 1.1 by SilverShot and Peace-Maker
 *           https://forums.alliedmods.net/showthread.php?t=336298
 * License:  GPL-3.0-or-later. Copyright (C) 2022 Silvers
 *
 * Changes from upstream:
 *   - The two StoreToAddress loops are verified patches (core/patch.sp): the call
 *     (E8 + 4-byte relative address) must be there, and is restored on unload.
 *     Upstream also accepted a site that already starts with 0x90; here that's
 *     treated as another plugin having patched it (conflict).
 *   - Obsolete gamedata (the GetPosAtHeight detour, AvoidNeighbors, Crash_Offset,
 *     Patch_Offset, OS) not carried over.
 */

static int g_LadderPatch_iChaseVictim = -1;
static int g_LadderPatch_iInfectedFlee = -1;

bool LadderPatch_Setup(GameData gd, char[] error, int maxlen)
{
	g_LadderPatch_iChaseVictim = MP_Patch_Setup(gd, "ladder_patch:chase_victim", error, maxlen);
	if (g_LadderPatch_iChaseVictim == -1)
	{
		return false;
	}
	g_LadderPatch_iInfectedFlee = MP_Patch_Setup(gd, "ladder_patch:infected_flee", error, maxlen);
	return g_LadderPatch_iInfectedFlee != -1;
}

bool LadderPatch_Enable(char[] error, int maxlen)
{
	return MP_Patch_Apply(g_LadderPatch_iChaseVictim, error, maxlen)
		&& MP_Patch_Apply(g_LadderPatch_iInfectedFlee, error, maxlen);
}
