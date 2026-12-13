/*
 * Module command_buffer: when the engine's command buffer is full, commands and
 * cvar changes are dropped ("Cbuf_AddText: buffer overflow") and cvars keep their
 * default values. More players and plugins make this common. Queue what didn't fit
 * and insert it again on the next frame.
 *
 * Upstream: [ANY] Command and ConVar - Buffer Overflow Fixer 2.11
 *           by SilverShot and Peace-Maker
 *           https://forums.alliedmods.net/showthread.php?t=309656
 * License:  GPL-3.0-or-later. Copyright (C) 2026 Silvers
 *
 * Changes from upstream:
 *   - Gamedata reduced to the left4dead2 Linux entry (engine library).
 *   - DEBUGGING code and the version cvar removed; functions prefixed CommandBuffer_.
 */

#define COMMANDBUFFER_ARGS_LENGTH 8192

static DynamicDetour g_CommandBuffer_hInsert;
static bool g_CommandBuffer_bNextFrame;
static ArrayList g_CommandBuffer_aCommands;

bool CommandBuffer_Setup(GameData gd, char[] error, int maxlen)
{
	return MP_Detour_Setup(gd, "l4d2mp::CCommandBuffer::InsertCommand", g_CommandBuffer_hInsert, error, maxlen);
}

bool CommandBuffer_Enable(char[] error, int maxlen)
{
	g_CommandBuffer_aCommands = new ArrayList(ByteCountToCells(COMMANDBUFFER_ARGS_LENGTH));
	return MP_Detour_Enable(g_CommandBuffer_hInsert, Hook_Post, CommandBuffer_InsertCommandPost, error, maxlen);
}

// Upstream also enables an empty pre-hook; DHooks doesn't need one for a post-hook.
static MRESReturn CommandBuffer_InsertCommandPost(DHookReturn hReturn, DHookParam hParams)
{
	// Inserted fine.
	if (hReturn.Value)
	{
		return MRES_Ignored;
	}

	// The buffer overflowed: add the command again on the next frame.
	if (!g_CommandBuffer_bNextFrame)
	{
		g_CommandBuffer_bNextFrame = true;
		RequestFrame(CommandBuffer_OnNextFrame);
	}

	static char sCurrentCommand[COMMANDBUFFER_ARGS_LENGTH];
	hParams.GetString(1, sCurrentCommand, sizeof(sCurrentCommand));
	g_CommandBuffer_aCommands.PushString(sCurrentCommand);

	// Suppress the "Cbuf_AddText: buffer overflow" message.
	hReturn.Value = true;
	return MRES_Override;
}

// Doesn't run while the server hibernates (e.g. on first start) until it wakes.
static void CommandBuffer_OnNextFrame(any unused)
{
	g_CommandBuffer_bNextFrame = false;

	// Swap lists so commands that fail again go to the next frame's list.
	// Clear() doesn't free memory, so delete and re-create, as upstream.
	ArrayList commands = g_CommandBuffer_aCommands;
	g_CommandBuffer_aCommands = new ArrayList(ByteCountToCells(COMMANDBUFFER_ARGS_LENGTH));

	static char sCommand[COMMANDBUFFER_ARGS_LENGTH];
	int length = commands.Length;
	for (int i = 0; i < length; i++)
	{
		commands.GetString(i, sCommand, sizeof(sCommand));
		InsertServerCommand("%s", sCommand);
		// Flush after each one; flushing once after the loop leaves cvars wrong.
		ServerExecute();
	}

	delete commands;
}
