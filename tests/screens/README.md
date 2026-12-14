# Claude Code screens

Screen texts the watchdog and the dashboard react to, one file per case. The file name starts with the
class `ac_screen_class` (lib.sh) must give: `continue`, `limit`, `access`, `harmless`, or `none`.
`tests/smoke.sh` checks every file. Some are shortened from real screens, `access-add-dir.txt` is the
folder-trust question newer Claude Code versions show for `--add-dir`. When a Claude Code version changes
a text, add the new screen here and adjust the pattern in `lib.sh`.
