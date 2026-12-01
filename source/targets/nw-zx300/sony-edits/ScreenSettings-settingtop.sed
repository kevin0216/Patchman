# Patchman NW-ZX300 r40: Settings straight from the sound settings pages of Sony's player.
# A busybox sed script for Sony's screen table /system/vendor/sony/bin/ScreenSettings.json
# (sha256 c090631ef9e333dfbab65717969316804380cb01253ec36b9bc0566249c4cc57): each of the eight
# "...FromPlayer" sound pages (lines 602 to 701 end their transition lists) gets the entry Sony's
# player screen has, SettingTop with history 1.
# Nextman Lite: and no DSEE HX page (Lite has none): DSEE HX's slots (player, USB DAC, and Settings'
# own, hidden in Lite) show DC Phase Linearizer instead (its view model; Sony's DseeHx.qml is Lite's
# DcPhaseLinearizer wrapper, 0x678bb6), so Sony's own links around them stay as they are: Sony gives
# that slot the equalizer in use for its SwipeRight. Links to DC Phase Linearizer's own slot (its
# SwipeUp condition 6, DSEE HX's SwipeLeft 1, Dynamic Normalizer's SwipeRight 2) go to DSEE HX's
# slot or past it; DC Phase Linearizer's own slot is no longer reached. VPT's entries are for models
# with VPT and stay.
# Result sha256 240ed23943840c562779cd55158b354dcd8481f0847c4e6c6f486eb875fcc7df.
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
73s/"viewmodel": "DseeHxModel" }/"viewmodel": "DcPhaseLinearizerModel" }/
84s/"viewmodel": "DseeHxModel" }/"viewmodel": "DcPhaseLinearizerModel" }/
170s/"viewmodel": "DseeHxModel" }/"viewmodel": "DcPhaseLinearizerModel" }/
507s/"next": "LenearizerFromPlayer"}/"next": "DseeHXFromPlayer"}/
525s/"next": "LenearizerFromPlayer"}/"next": "DseeHXFromPlayer"}/
543s/"next": "LenearizerFromPlayer"}/"next": "DseeHXFromPlayer"}/
561s/"next": "LenearizerFromPlayer"}/"next": "DseeHXFromPlayer"}/
1001s/"next": "LenearizerFromPlayer"}/"next": "DseeHXFromPlayer"}/
648s/"next": "LenearizerFromPlayer" }/"next": "DynamicNormalizerFromPlayer" }/
680s/"next": "LenearizerFromPlayer" }/"next": "DseeHXFromPlayer" }/
1071s/"next": "LenearizerFromDAC"}/"next": "DseeHXFromDAC"}/
1084s/"next": "LenearizerFromDAC"}/"next": "DseeHXFromDAC"}/
752s/"next": "LenearizerFromDAC" }/"next": "DynamicNormalizerFromDAC" }/
778s/"next": "LenearizerFromDAC" }/"next": "DseeHXFromDAC" }/
