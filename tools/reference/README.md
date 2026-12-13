# Reference files for the checks

`left4dhooks.l4d2.txt` is the gamedata file from Left4DHooks 1.175 (the version of the
vendored `scripting/include/left4dhooks*.inc`), by SilverShot and contributors, GPL-3.0:
https://forums.alliedmods.net/showthread.php?t=321696

`tools/check_gamedata.py` reads it to warn when our gamedata carries a signature that
Left4DHooks already provides. Nothing here is compiled or shipped. Replace the file when
the vendored Left4DHooks includes are updated.
