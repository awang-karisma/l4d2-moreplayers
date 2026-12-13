/*
 * Module witch_target: a startled witch looks up her attacker by character, so with
 * duplicate characters she can switch to a different survivor. Patch the character
 * check in WitchAttack::GetVictim so she keeps her actual target.
 *
 * Upstream: [L4D1/2]Witch_Target_Patch 1.4 by Lux (LuxLuma)
 *           https://github.com/LuxLuma/Left-4-fix/tree/master/left%204%20fix/witch/witch_target_patch
 * License:  GPL-3.0-or-later. Copyright (C) 2019 LuxLuma
 *
 * Changes from upstream:
 *   - On L4D2 Linux upstream applies exactly one patch (GetVictim +12: jz 0x74 ->
 *     jmp 0xEB) and returns; the OnStart/OnAnimationEvent/Update/OnContact sites
 *     have no Linux offsets for L4D2. Only that patch is ported, as a verified
 *     patch (core/patch.sp) restored on unload.
 *   - The 0x75 -> NOP NOP alternative isn't ported (not the Linux L4D2 byte).
 *   - L4D1 branch, version cvar and WindowsOrLinux offset removed.
 */

static int g_WitchTarget_iPatch = -1;

bool WitchTarget_Setup(GameData gd, char[] error, int maxlen)
{
	g_WitchTarget_iPatch = MP_Patch_Setup(gd, "witch_target:get_victim", error, maxlen);
	return g_WitchTarget_iPatch != -1;
}

bool WitchTarget_Enable(char[] error, int maxlen)
{
	return MP_Patch_Apply(g_WitchTarget_iPatch, error, maxlen);
}
