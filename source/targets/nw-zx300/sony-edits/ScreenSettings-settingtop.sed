# Add SettingTop to the player's sound pages, DC Phase in DSEE's slot (busybox sed)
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
