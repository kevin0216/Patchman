# Patchman NW-ZX300 r40: Settings straight from the sound settings pages of Sony's player.
# A busybox sed script for Sony's screen table /system/vendor/sony/bin/ScreenSettings.json
# (sha256 c090631ef9e333dfbab65717969316804380cb01253ec36b9bc0566249c4cc57): each of the eight
# "...FromPlayer" sound pages (lines 602 to 701 end their transition lists) gets the entry Sony's
# player screen has, SettingTop with history 1. Result sha256 2e5d73b290741298d287f8baba481716db794639c4a066f8ecf170fb5525574d.
# Install: check the hash, keep the original (ScreenSettings.json.pm-orig), sed -f this, check the result.
602s/}$/},/
602a\
\        { "action": "SettingTop",                   "condition": 0,   "history": 1,   "next": "SettingTop" }
615s/}$/},/
615a\
\        { "action": "SettingTop",                   "condition": 0,   "history": 1,   "next": "SettingTop" }
628s/}$/},/
628a\
\        { "action": "SettingTop",                   "condition": 0,   "history": 1,   "next": "SettingTop" }
639s/}$/},/
639a\
\        { "action": "SettingTop",                   "condition": 0,   "history": 1,   "next": "SettingTop" }
654s/}$/},/
654a\
\        { "action": "SettingTop",                   "condition": 0,   "history": 1,   "next": "SettingTop" }
666s/}$/},/
666a\
\        { "action": "SettingTop",                   "condition": 0,   "history": 1,   "next": "SettingTop" }
682s/}$/},/
682a\
\        { "action": "SettingTop",                   "condition": 0,   "history": 1,   "next": "SettingTop" }
701s/}$/},/
701a\
\        { "action": "SettingTop",                   "condition": 0,   "history": 1,   "next": "SettingTop" }
