#!/bin/sh
# Adapted from Cinder's updater mount verification. /proc may be absent.
album_mount_data() {
    AM_DATA=${1:-/data}
    AM_MOUNTS=${2:-/proc/mounts}
    if "$BB" grep -q " $AM_DATA " "$AM_MOUNTS" 2>/dev/null; then
        echo "state: data already mounted"
        return 0
    fi
    "$BB" mkdir -p "$AM_DATA" || return 1
    AM_MARKER="$AM_DATA/.sony_album_premount"
    AM_TOKEN="sony-album-premount $$"
    AM_SENTINEL=0
    if (echo "$AM_TOKEN" > "$AM_MARKER") 2>/dev/null; then
        [ "$("$BB" cat "$AM_MARKER" 2>/dev/null)" = "$AM_TOKEN" ] && AM_SENTINEL=1
    fi
    album_data_mounted() {
        if [ "$AM_SENTINEL" = 1 ]; then
            [ "$("$BB" cat "$AM_MARKER" 2>/dev/null)" != "$AM_TOKEN" ]
        else
            "$BB" grep -q " $AM_DATA " "$AM_MOUNTS" 2>/dev/null
        fi
    }
    mount -t ext4 -o rw /emmc@usrdata "$AM_DATA" 2>/dev/null || :
    if ! album_data_mounted; then
        mount -o remount,rw /emmc@usrdata "$AM_DATA" 2>/dev/null || :
    fi
    if ! album_data_mounted; then
        mount -t ext4 -o rw /dev/block/mmcblk0p28 "$AM_DATA" 2>/dev/null || :
    fi
    AM_OK=0
    album_data_mounted && AM_OK=1
    "$BB" rm -f "$AM_MARKER" 2>/dev/null
    [ "$AM_OK" = 1 ] || return 1
    echo "state: data mount verified"
}

#!/bin/sh
BB=/xbin/busybox
[ -x "$BB" ] || BB=/system/xbin/busybox
[ -x "$BB" ] || exit 0
BIN=/system/vendor/sony/bin
ROOT=/system/vendor/sony-peq
STATE=/data/sony-peq
BOOT=/system/bin/bootswitcher.sh
ORIGINAL_HAGO=fe4adf07775dc447c18a22a63fb0b59168cce9159bfc509d122ae3d991248a85
ORIGINAL_BOOT=7675f7d234b0abadf2909f2e9a274d51fe1d02620d776c4ac6d2ce865ecac358
ORIGINAL_LAUNCH=b56b7f7a4d8ba8b450711f8b71fdc19890af2e7fafea467364c3c713def41928
WRAPPER_SHA=b4d7fa12b72be559f628b077fc8286d6377f177d268f01965649c21070a91dce
BOOT_SHA=80a34a619b77165ba66018cc845c7f0ba24b21774caab303c2264c2b4bf9323c
LAUNCH_SHA=7e9e4d9ac22a0998e40e7443acb443444e940efb5ea7499dd68e27c17769daac
BUILD_ID=acafa0d2ddf0c001b01e6fe0b834ef862ee9ca56e6602cbaa5a69590b7d83ccb
fail() { echo "ERROR: $*"; sync; exit 0; }
hash_is() { [ "$("$BB" sha256sum "$1" 2>/dev/null | "$BB" cut -d' ' -f1)" = "$2" ]; }
put() {
    "$BB" cp "$1" "$2.peq-tmp" || return 1
    "$BB" cmp -s "$1" "$2.peq-tmp" || return 1
    "$BB" chown "${4:-0:0}" "$2.peq-tmp" || return 1
    "$BB" chmod "$3" "$2.peq-tmp" || return 1
    "$BB" mv -f "$2.peq-tmp" "$2"
}
restore_daemon() {
    hash_is "$BIN/hagodaemon" "$ORIGINAL_HAGO" && return 0
    if [ "${1:-}" != recovery ]; then
        known_wrapper "$BIN/hagodaemon" || return 1
    fi
    hash_is "$BIN/hagodaemon.peq-original" "$ORIGINAL_HAGO" || return 1
    mount -o remount,rw /system 2>/dev/null || mount -o remount,rw /emmc@android /system 2>/dev/null || return 1
    put "$BIN/hagodaemon.peq-original" "$BIN/hagodaemon" 755 0:2000 || return 1
    hash_is "$BIN/hagodaemon" "$ORIGINAL_HAGO"
}

# Never leave an incomplete replacement consuming the destination filesystem.
put() {
    if ! "$BB" cp "$1" "$2.peq-tmp" ||
       ! "$BB" cmp -s "$1" "$2.peq-tmp" ||
       ! "$BB" chown "${4:-0:0}" "$2.peq-tmp" ||
       ! "$BB" chmod "$3" "$2.peq-tmp" ||
       ! "$BB" mv -f "$2.peq-tmp" "$2"; then
        "$BB" rm -f "$2.peq-tmp"
        return 1
    fi
    staged # r41: the update screen's progress bar (never fails)
}
restore_if_changed() {
    "$BB" cmp -s "$1" "$2" && return 0
    put "$@"
}
available_kib() {
    FREE_KIB="$("$BB" df -Pk "$1" 2>/dev/null | "$BB" awk 'NR>1 {print $(NF-2)}' | "$BB" tail -1)"
    case "$FREE_KIB" in ''|*[!0-9]*) return 1 ;; esac
    echo "$FREE_KIB"
}
require_space() {
    FREE_KIB="$(available_kib "$1")" || fail "Cannot determine free space: $1"
    echo "space: $1 available=${FREE_KIB}KiB required=${2}KiB"
    [ "$FREE_KIB" -ge "$2" ] || fail "Insufficient space on $1; need ${2}KiB, available ${FREE_KIB}KiB"
}
# r41 replaces what the boot guard pins (wrapper, shim, profile, BUILD_ID), so a failed install must
# not leave the new guard, shim and profile next to the old wrapper fail() puts back: the guard would
# switch PEQ and DSEE Ultimate off at the next boot. Before the first change the installed guard,
# shim and profile get a second name (a hard link on /system: no space, and put()'s mv keeps the old
# file), and the armed build is noted. fail() then gives back the set that matches the daemon it
# leaves; a successful install drops the links.
BACKEND_FILES="boot.sh libsony_peq.so sony-peq-profile"
backend_snapshot() {
    for f in $BACKEND_FILES; do
        "$BB" rm -f "$ROOT/$f.peq-before" || return 1
        if [ -f "$ROOT/$f" ]; then "$BB" ln "$ROOT/$f" "$ROOT/$f.peq-before" || return 1; fi
    done
    ARMED_BEFORE=
    if [ -e "$STATE/armed" ]; then ARMED_BEFORE="$("$BB" cat "$STATE/armed")" || return 1; fi
}
backend_restore() {
    BACKEND_SNAPSHOT=0
    # The old set goes back only with the old daemon (if the daemon rollback failed, the new set matches the new wrapper).
    BACKEND_KEEP=1
    if [ "$MUTATED" = 1 ] && "$BB" cmp -s "$TMP/before-daemon" "$BIN/hagodaemon"; then BACKEND_KEEP=0; fi
    for f in $BACKEND_FILES; do
        [ -f "$ROOT/$f.peq-before" ] || continue
        if [ "$BACKEND_KEEP" = 1 ] || "$BB" cmp -s "$ROOT/$f.peq-before" "$ROOT/$f"; then
            "$BB" rm -f "$ROOT/$f.peq-before"
        elif "$BB" mv -f "$ROOT/$f.peq-before" "$ROOT/$f"; then
            echo "restored: $ROOT/$f"
        else
            echo "WARN: $ROOT/$f not restored; PEQ stays off until Patchman is installed again"
        fi
    done
    [ "$BACKEND_KEEP" = 0 ] || return 0
    [ "$("$BB" cat "$STATE/armed" 2>/dev/null)" != "$ARMED_BEFORE" ] || return 0
    if [ -n "$ARMED_BEFORE" ]; then echo "$ARMED_BEFORE" > "$STATE/armed"; else "$BB" rm -f "$STATE/armed"; fi ||
        echo "WARN: armed build not restored; PEQ stays off until Patchman is installed again"
}

known_usbawake() {
  hash_is "$1" "09bd3a92caf2a22f8ad837f7aa4c8c2c1e9ea948baf7e664d93c4f010c1f9a1e" && return 0
  return 1
}

known_dsee() {
  hash_is "$1" "5cba8c8637024d948bf0380c34218f250d86355f155961997deeda6b6a8e43b5" && return 0
  hash_is "$1" "0ea608618c1688e97acac89654aec0758fd5d9162646d0ac7e51cd101a8503c1" && return 0
  hash_is "$1" "37ddf30c036ae5c29a16ea04fc2e0e37039aa9f4f3b85a5f06382b2789901ce8" && return 0
  hash_is "$1" "0248912bdddbdd1653f3709d290f2df882e26cc0c4e791eaeac5fa5d935b2b5d" && return 0
  hash_is "$1" "6fe3ecd578fe598c8995ec150e894a8cbc2e7b726ba29c21ee8b19143275e05a" && return 0
  hash_is "$1" "c1104023432a825e18d4e1270cd03ed35ad633a606e914fc6af5b5b34e2a32af" && return 0
  hash_is "$1" "e56b5ba74f07a8c6e3cd5ac847739bf3d3c8be74b9654431916a598f470a4cf2" && return 0
  return 1
}

# r41: the Cortex-A7 builds (overlay.json members wrapper, shim, profile, ui-helper) first, then the
# files they replace (v1.5.1, on the player now): an installed Patchman is recognised either way.
# tools/pin-zx300.py keeps these lists as it keeps known_player.
known_wrapper() {
  hash_is "$1" "b4d7fa12b72be559f628b077fc8286d6377f177d268f01965649c21070a91dce" && return 0
  hash_is "$1" "74715c1c09cdb0c7b034e4b3629eebb04ed49054748e4e60f6101c8f2e8d6e57" && return 0
  return 1
}
known_shim() {
  hash_is "$1" "587e7b085fca1e4f6ab5e99e76bf29cde5a6c3e13029b9d1b4097ee87a93aaec" && return 0
  hash_is "$1" "38d0fadda997b6b94c8785083436218d722dd1c4831d9c3ed8c20f04bedcdb5d" && return 0
  return 1
}
known_profile() {
  hash_is "$1" "6c8b23b3cd649856f2b8bb778e8ad69cb5291d406079c4f754ab0b62eb15d79e" && return 0
  hash_is "$1" "4edaacc2990942d43ca9546b41ca8b2d9452e35c88beacb7acbd0c709c92a98a" && return 0
  hash_is "$1" "590d77e4aa4ba1ce750a307283d31d3b41a6dbb8c79b3e711543393009b4ae5a" && return 0
  return 1
}
known_ui_helper() {
  hash_is "$1" "e42373ba09d8e93003518ea356c84392900ef4ca58352b381e2d1d5d9d067284" && return 0
  hash_is "$1" "7b2d7aa13ea4945fc75fcaa8460173dc0596d5a6f88cf8258f63dafc2471a0fb" && return 0
  hash_is "$1" "d4a7936da4e8b6d1a389ef19db1b861f5eb897d33ed116e56c947e6c5b0ce5b0" && return 0
  return 1
}

known_player() {
  hash_is "$1" "d6fe8ecb83cb5fafd638ce05abaace86c42cf63d60afdc3582800458a16da4d7" && return 0
  hash_is "$1" "d74f797acf0dab7f6646b78d79b773d3742368ff5fbb7725c79042523215b486" && return 0
  hash_is "$1" "95061e2d72053df19e6ed45f87c1d5b6694f1b9a70e0e54c6984f4be54d2c2e7" && return 0
  hash_is "$1" "01a3c3a09dc0827bf5f9f45b4437d8477995862c2577a00bad859f8733cd9a12" && return 0
  hash_is "$1" "5d50aca00fb4bb9af5aed33411ccac445cd758e5ac0e412457a90d85b71f8118" && return 0
  hash_is "$1" "d89f2f11aa7db5835b40a94f2861a192f944a3cb8883c7d52aa6fba7251008ac" && return 0
  hash_is "$1" "b6e7d5c59401f03ecab57ef44d4206b3f02f4699a3fe13421da0c48cb8d2fd64" && return 0
  hash_is "$1" "a464d03a3501f73ebc70abb6bc19b34f787b87d57bf4a0ccb24e96f9929ab6eb" && return 0
  hash_is "$1" "50a657c1f7755e4c6f7d01a8165c9157490c410fbcade5297a46d1f91124a868" && return 0
  hash_is "$1" "136212367491e3216f95004e2ff6cc0d8334bad924c22e1391ca7489b325b122" && return 0
  hash_is "$1" "c48752fae11ba167eb7e5b151a9ba90353c0414da03af63e065493cae8513775" && return 0
  hash_is "$1" "c43baacc01fb454545bc6d424fa633f90e9872fe135e2df401a3b660a5292403" && return 0
  hash_is "$1" "12a808f0dc7a81327bf6ee466651b31fc237c69849836130414776ee8a7282b7" && return 0
  hash_is "$1" "ee090075258dd9b2fef84a2d43e8e15f58f55345f3fe73484ddd816438e774a3" && return 0
  hash_is "$1" "11efffd69c4e741ca098741b230057b6fa087fab1f58235f978220ffe1f15e01" && return 0
  hash_is "$1" "456deb916657f413e58c69a923d53820917312eedcd255f7830f54796ac8d0d9" && return 0
  hash_is "$1" "e690178755fd7a5dd1c51160cc66f3c19b62e4bb7bcf8eb7786a2259cb20c7f5" && return 0
  hash_is "$1" "3f5c6bbdf867f4cf0d1ac3a2b1b71d9fb3475e28edd30c06d8bd1153f69ed19c" && return 0
  hash_is "$1" "77e628d81767c36c7df2cdcc91cf7f0bc14aba94a3f1d79ee52a8cc8acceb121" && return 0
  hash_is "$1" "b4020f1db00a90a180034d9ee0c86aaaeb41c86f4e3d9a8f455ecd20b39ca889" && return 0
  hash_is "$1" "f12f477147a3c8f49049a46483cd5088c1153d127071b6f713f92e7b46385b9f" && return 0
  hash_is "$1" "593e8880c0f30e029594922bc307d9e66178d20e5acaf474551cc7222d444c8b" && return 0
  hash_is "$1" "f4f5d530d6612e0027dbf97723f1b365867ec2e727e25099b809bbeadc528775" && return 0
  hash_is "$1" "2ebcc3c32406c6f3e6cf067715184b4f19100577cf968f6ced55f1743a764b72" && return 0
  hash_is "$1" "350f4f3c52dfb8dde9daa598fc0f7c8c6c1d743b8b68dc36e2e2b2277cc86edd" && return 0
  hash_is "$1" "ac88dc0b800b7e590a50b8370700fda1b165b1229b0d292ba170e6837291ca61" && return 0
  hash_is "$1" "2678b8a55c696b72db7140dbaa834f91bfc675e691fa884562fe1635437562ea" && return 0
  hash_is "$1" "3e7bdb894cf9a1a8599f04651168fdcfe524c5c829113900b7b6e99f45413a2d" && return 0
  hash_is "$1" "5dac3d022189a3e940b0cc8fb7ecdb93baebf82c01dc35c86638a72c02397830" && return 0
  hash_is "$1" "9f4dc0e4b9d53c4847d63c2226bc72c30276c2373b6268424f83b0c1e5e5b6c9" && return 0
  hash_is "$1" "a3856572beeea8c39d29f0b0eebe3b1b040e645121ba728ff7a7eab11efc8b0e" && return 0
  hash_is "$1" "c7667d5ce808fc5954c5a28b7f04f35f11fd6f1ad49d2c2be274625141c30e34" && return 0
  hash_is "$1" "eb0ac7270fc7bca791288d632ccab35c75e61e0884a329a965845b709ba037da" && return 0
  hash_is "$1" "5dac3d022189a3e940b0cc8fb7ecdb93baebf82c01dc35c86638a72c02397830" && return 0
  hash_is "$1" "9f4dc0e4b9d53c4847d63c2226bc72c30276c2373b6268424f83b0c1e5e5b6c9" && return 0
  hash_is "$1" "a3856572beeea8c39d29f0b0eebe3b1b040e645121ba728ff7a7eab11efc8b0e" && return 0
  hash_is "$1" "eb0ac7270fc7bca791288d632ccab35c75e61e0884a329a965845b709ba037da" && return 0
  hash_is "$1" "ff6b170cf5cce72fa90335a7e77ffe3d29c2282a89c2fd0a02c65fc1b1c47660" && return 0
  hash_is "$1" "5dac3d022189a3e940b0cc8fb7ecdb93baebf82c01dc35c86638a72c02397830" && return 0
  hash_is "$1" "8c61237d1193790029042aac947d21692eb19315220f9c52db86eaa89373f93a" && return 0
  hash_is "$1" "9f4dc0e4b9d53c4847d63c2226bc72c30276c2373b6268424f83b0c1e5e5b6c9" && return 0
  hash_is "$1" "a1bd12df6426dcb1cbb1bf19dd60a211828da19ddcd40cd34145a47d55e9a2f9" && return 0
  hash_is "$1" "23a5e1cd971b701dcf5d86e4fdbccfcd4573670d8ca3bdd4746bf9e4f425e056" && return 0
  hash_is "$1" "603c2a1c1a93a66132b85ee9b001232f5be967d7c0d5d5432f6c86a3d97f42a4" && return 0
  hash_is "$1" "5edc193715299e07238ea18f41bf778564df23f4b6788e98a2b9ba65ceb1330f" && return 0
  hash_is "$1" "981335589c7fdc5380764d51a8d3ea9f3a55789e1e66e5b4588a7536185a061d" && return 0
  hash_is "$1" "4019059b3bfc8e5296ccc18eeac5b1d9b57be1c4886717c9ae797a8b59e096a9" && return 0
  hash_is "$1" "63cec578f8eb75ac35ccaee2cead180ebe987cd1d3d6fbc04d02080bba3b9ecb" && return 0
  hash_is "$1" "04d9e3700173bbd92714318134dc955a1f8c949cf2613717d32d415da53ae7aa" || hash_is "$1" "0bacf756d34d7eae98ca2095ebb6be62150fc2747b6611c31a834478ae362967" || hash_is "$1" "171749afa0a1fba5252e15d308c47602110dfe19ccbc15d389204e215e27bdf9" || hash_is "$1" "18a0715d6f52c4b672679fe455fdfb2477891f9b474e04c955bca93d032153b1" || hash_is "$1" "27346894f118ff80aad15d154e6782862642a71856eea4d7989eb0bf6b00a9ce" || hash_is "$1" "2866d06db0208eafa78ee63bd0d057d1a1b7bb1e7f35a2615bc00124e4488328" || hash_is "$1" "3bfb9cd2e1c19d0cc6b9b4be3340b0f97408d80cafd3eaaa550a5f41f5c26920" || hash_is "$1" "3faa9c835e4d4a0ef5122863fa180b4f3e907b2e64f62ca1deb7b1080a0291a4" || hash_is "$1" "44d65f50b296d341bcb1f952aa5df5c5749c1ba2f32f3ea7b971252b1d3d5b25" || hash_is "$1" "46356ff807d28bce13f91b9d632d3dc36b0e968cd8a672f329e9741b2eaf29da" || hash_is "$1" "4e655e4dc5639dc1fcbad0e8f5162f4ea2b022105464c7a67ea05ceb9b275525" || hash_is "$1" "53efcd59b471600d11c9740c3b1cc851232e10cefa663cedb017438388bcbaed" || hash_is "$1" "5fcc8d9e0feffc47cf475ad9140eda7b3618f78a4adec45c91d13de453a13e78" || hash_is "$1" "66fa72c8462a3b811ff47aef07c35e04a9a03d890e0049406c62e33cb7ebfd5f" || hash_is "$1" "6cf14803937b0a6288edb5051206d0055b83d7edbc12a30e27437ea073f96aad" || hash_is "$1" "6d92e5ab8977baab9cc2c1e8662555b070fdf4a00e2895cd28bc72fc230823a0" || hash_is "$1" "7d869a20c43e39c838caf31b231081df26a6483e51e0c1cbb37c0862a7877b26" || hash_is "$1" "8b5ce95fca8800d4883b9d34b8deed75ad48496e41a4af9d9114a6f038c321e3" || hash_is "$1" "9435227e4f1d86c2e7a4f05c82743836e60be7da8031610b0a74f7e9b026e69d" || hash_is "$1" "9d5c669c6a252529cc1fc95033d55228668d2d8b7269e803e8f3aebb885f1a6a" || hash_is "$1" "af584f917ac0c8b8846a42bfda4fb9735b46fb2e88051ae5da2cfaa21a851eb0" || hash_is "$1" "b6749522f599dc6d618a2af38aba5899dccb11eda1a6cbb19d5759c6194364e6" || hash_is "$1" "c1af5405f827f20c63f52673edf89f435f9d3b51d26df56e29d910ce2a6677b7" || hash_is "$1" "c866867bb5cc7108507f74b982320842f5f8d0264ba4c506d30de18b1363360f" || hash_is "$1" "ca619c7c2bdcf04ee767b9854be641d999699e3eaac9155509eef8c848a8b867" || hash_is "$1" "d3d35c411c3e461c2844e9d1f0308fcc34584faa8cf8753bef7ff24ca8e58f85" || hash_is "$1" "d44c39f1667673547b01c9d3f96943e7602c8abaee2acffae28d4452a2a29b04" || hash_is "$1" "e2290c55ed4d1bb844ff40353fda7b1d87b3b1678a9585beba2796ce4660f70a" || hash_is "$1" "e23f768be43f4bb2e8a164184198904bf5cc81d0a7fc05647e4fb116c7abd92a" || hash_is "$1" "ed2dcbb244c44e651f454dded96a62c6cf5f436f7205fa203eea42c2a7a30a31"
}
known_launcher() {
  hash_is "$1" "f72e6ef86a8f6d8e7e1dd577748d738522ff3afad55e48567658adb55378667e" && return 0
  hash_is "$1" "1dee8f0f4ea8664f837236375b30268758e3a0c4ec0a47aef187b877e928a6ac" && return 0
  hash_is "$1" "ec966ab061a815c4d078a1c11015f1e3e49ecc695bceba251f903ef1084fc5df" && return 0
  hash_is "$1" "33ebff4a59df3d754536e2829301d58fdfad560423b0ff964a3e18add8685c6b" && return 0
  hash_is "$1" "6a5ace3c0c23cf610244561ed58f54729c0004576b333b49edfcd7a39803f0f6" && return 0
  hash_is "$1" "fb4d829347c7599bfce185d2cb80cf1b54a0c79dfdcdf984dcde1a6de58bbce8" && return 0
  hash_is "$1" "d17da339c23ce2c16ba998e3de0872f26595b72c81956411af39347509ca79e2" && return 0
  hash_is "$1" "328ee10f086c9faeecd155401a826e8625f800b0121edf32bc902a03636e4b33" && return 0
  hash_is "$1" "71595170e067d4625ea11d1f5f6f223388d7e80f98e6402fbb89e9bdc4c61877" && return 0
  hash_is "$1" "ddf8fe7b5b087eadd18e13f4c413f57a623740b2506bdc1bc5b3ce448dd18b41" && return 0
  hash_is "$1" "99813adc7fa6d66c555e37f0075d4a3e618ab360370dd9882fabf89265765217" && return 0
  hash_is "$1" "1d61751a34427fdb6ad6e362be67aed8cf62c0b945645496aa18729ed849ecc1" && return 0
  hash_is "$1" "1d61751a34427fdb6ad6e362be67aed8cf62c0b945645496aa18729ed849ecc1" && return 0
  hash_is "$1" "1d61751a34427fdb6ad6e362be67aed8cf62c0b945645496aa18729ed849ecc1" && return 0
  hash_is "$1" "1d61751a34427fdb6ad6e362be67aed8cf62c0b945645496aa18729ed849ecc1" && return 0
  hash_is "$1" "1d61751a34427fdb6ad6e362be67aed8cf62c0b945645496aa18729ed849ecc1" && return 0
  hash_is "$1" "a370f558d9ae32c73bf00f98a9bb1f6936c19d593bb988f3f9573abcf09f51eb" && return 0
  hash_is "$1" "16776766acad8995b37f73327543ec9c0d8d9b6ec35742a4e16ee096f0a86659" || hash_is "$1" "2d308c288843ae786a3a245bdcd8a0b7907397b68447ee8be8ea1fe4116590a0" || hash_is "$1" "2f19442a4ab9558ca82c7169f0b44ef538fc432b74f470b04c94fd22513e1b14" || hash_is "$1" "4d5d9965367b417cbbd8cd3c2a620b06e7b3d614a5b6295155a9450f7ac339a6" || hash_is "$1" "5a0206611fae40bda481dacd0db0f32e8a5102ef291547987444292e00b3f951" || hash_is "$1" "63f63ea97b314c0c069fc778c13d2638c6ebae290590ee93091e6e2355c03c42" || hash_is "$1" "65fa43be9aa54fe467ea00be3c988999f3325f32b9b8b93ce98eb8f7a8fc09be" || hash_is "$1" "6ca0bfc02828b9b334637fc1b5d11c8d0b74bd144cd5fd71b671e655a3aa5342" || hash_is "$1" "718403b146ecd5295d1a642a74d763a2a9f66b6336980b3bd27fb89036fd58dc" || hash_is "$1" "73cf038b29b145a91e331ec1e8acdf6a332e0a889ccb96ca617dc1c2b22044e8" || hash_is "$1" "780dd41be79ef581a21d289e19e1778c4ffe592d70fce5e3acd3af03f4a41d02" || hash_is "$1" "7c5b47b678112e6030a50414e58dc774a505bf6d99983c38bbc3ca7db0e0e635" || hash_is "$1" "7e9e4d9ac22a0998e40e7443acb443444e940efb5ea7499dd68e27c17769daac" || hash_is "$1" "abcddb42a6b20ea5e3734b4c8a84834e2b34c5edc875e56f7c38a54ab0157a62" || hash_is "$1" "ad6f7f2af975da1d5b723bffdd2f42ef94053550176cbeeea41b98c8f1dceb87" || hash_is "$1" "b56b7f7a4d8ba8b450711f8b71fdc19890af2e7fafea467364c3c713def41928" || hash_is "$1" "bd1545aeae789141afa18772557a59c6caf0db41d33e411104f78e6c6bbaf8e6" || hash_is "$1" "c06a997ce0d400732152fe79eaad8bc9b7a366a98bb5d7bc53c668c56fc97720" || hash_is "$1" "c53c173613790e602fe8f4bba0f62378726dd12806de4ab7b0edd368a3cffa76" || hash_is "$1" "d746ebe52fd334b3399a9a41451e8c54ae7632295dac40f802a5a69345911490" || hash_is "$1" "e7659aa310adef4fc0485a2bd0b4f40aa31417b9f0ed00bdd94f1b363a6ad3af"
}
# BEGIN ZX300 PREFLIGHT
# NW-ZX300 port. Walkman One for ZX300 (01.10, internal 3.02) restores
# /system/etc/.mod/HgrmMediaPlayerApp_n over the active player on every boot
# (sbin/boot_complete.sh, energize). That _n binary is byte-identical to the
# NW-A55 Walkman One 3.02 player this release was built from, so the released
# payload is reused unchanged. Only the base checks below are ZX300-specific.
PLAYER_BASE=f515f75e48e84460c18707e5408c6c09c26a77a13deccdee23e220dc81f49124
# Same binary after Wampy's one-byte "CUE Sheets" icon patch (offset 2542992).
PLAYER_WAMPY_CUE=deb5e30faf7854894729583d34da67ea63f7f526d1180591209b89abc169b2e1
# Walkman One NPAudio (Nayparm hardware mod) player: a different UI build.
PLAYER_NPAUDIO=1ab88b1fd7287fc4489f1de56940b4f189d2ddb16e1864fc2a06b8a2d072d0f1
ZX300_MARKER=/system/etc/.mod/stockrevert/StockRevert_Walkman_One_ZX300.exe
W1_PLAYER=/system/etc/.mod/HgrmMediaPlayerApp_n
# zx300_preflight MARKER W1_PLAYER ACTIVE_PLAYER: print one state word.
zx300_preflight() {
    [ -f "$1" ] || { echo not-zx300; return 1; }
    hash_is "$2" "$PLAYER_BASE" || { echo unsupported-walkman-one; return 1; }
    if hash_is "$3" "$PLAYER_BASE"; then echo native; return 0; fi
    if hash_is "$3" "$PLAYER_WAMPY_CUE"; then echo wampy-cue; return 0; fi
    if hash_is "$3" "$PLAYER_NPAUDIO"; then echo npaudio; return 1; fi
    echo unknown-active-player
    return 1
}
# END ZX300 PREFLIGHT
exec >>/contents/Patchman-install.log 2>&1
echo "Nextman Lite installer, based on Patchman v1.5.1 (NW-ZX300 port r42-lite1)"
PM=/system/vendor/patchman
CFG=$BIN/HgrmMediaPlayerApp.appcfg
TMP=/data/patchman-install-stage
ARCHIVE_STAGE=/contents/.patchman-install-stage
MUTATED=0
BACKEND_SNAPSHOT=0
STAGING_READY=0
ARCHIVE_READY=0
fail() {
    PB= # r41: a failed install leaves the progress bar where it is
    echo "ERROR: $*"
    RECOVERY_NEEDED=0
    if [ "$MUTATED" = 1 ]; then
        restore_if_changed "$TMP/before-config" "$CFG" 644 || { echo "ERROR: config rollback failed"; RECOVERY_NEEDED=1; }
        restore_if_changed "$TMP/before-daemon" "$BIN/hagodaemon" 755 0:2000 || { echo "ERROR: daemon rollback failed"; RECOVERY_NEEDED=1; }
        restore_if_changed "$TMP/before-boot" "$BOOT" 755 || { echo "ERROR: boot rollback failed"; RECOVERY_NEEDED=1; }
    fi
    if [ "$BACKEND_SNAPSHOT" = 1 ]; then backend_restore; fi
    if [ "$STAGING_READY" = 1 ] && [ "$RECOVERY_NEEDED" = 0 ]; then
        "$BB" rm -rf "$TMP"
    fi
    if [ "$ARCHIVE_READY" = 1 ] && [ "$RECOVERY_NEEDED" = 0 ]; then "$BB" rm -rf "$ARCHIVE_STAGE"; fi
    if [ "$RECOVERY_NEEDED" = 1 ]; then
        echo 1 > "$TMP/RECOVERY_REQUIRED"
        echo "Recovery snapshots retained: $TMP"
    fi
    sync
    exit 0
}
native_config() {
    # r41: a fresh install has no backup yet; test for it so grep does not log an error.
    [ -f "$1" ] && "$BB" grep -q '^name: HgrmMediaPlayerApp$' "$1" && "$BB" grep -Eq '^command: (HgrmMediaPlayerApp|/system/vendor/sony/bin/HgrmMediaPlayerApp)$' "$1"
}
# r41: Sony's update screen. fwpchk fills its progress bar to 10% while it checks a package and fwpup
# fills the rest while it writes partitions; this script writes files, so the bar stayed at 10% until
# the reboot. The updater's own /bin/fwfb has the bar's mode: fwfb -p FROM TO fills it from FROM% to
# TO% as fwpup does (white, row 599 of the shown fb0 page, x 40-439). progress N moves the bar on to N%:
# in the background, with no output and no file open on /contents (which must unmount after this
# script), so drawing can neither fail nor slow the install; without fwfb it does nothing.
PB=/bin/fwfb
PB_AT=10
PB_PID=""
# r41: one fwfb at a time. fwfb sets the frame buffer up itself (FBIOPUT_VSCREENINFO) before it draws,
# so two at once lost segments: Remove's few quick steps showed only the bar's two ends. A step that
# comes while one still draws is left to the next (which draws from where the bar is); 100 waits its
# turn, and the script waits for it before it ends (at most 2 s each; a finished fwfb may linger as a
# zombie, state Z, until the shell reaps it).
pb_busy() {
    [ -n "$PB_PID" ] && [ -d "/proc/$PB_PID" ] && ! "$BB" grep -q '^[0-9]* ([^)]*) Z' "/proc/$PB_PID/stat" 2>/dev/null
}
pb_wait() {
    PB_N=0
    while pb_busy && [ "$PB_N" -lt 40 ]; do "$BB" usleep 50000 2>/dev/null || break; PB_N=$((PB_N + 1)); done
}
progress() {
    [ -x "$PB" ] && [ "$1" -gt "$PB_AT" ] 2>/dev/null && [ "$1" -le 100 ] || return 0
    if pb_busy; then
        [ "$1" -lt 100 ] && return 0
        pb_wait
    fi
    "$PB" -p "$PB_AT" "$1" </dev/null >/dev/null 2>&1 &
    PB_PID=$!
    PB_AT=$1
}
# progress_of DONE ALL FROM TO: the bar at FROM + (TO - FROM) * DONE / ALL percent (nothing unless ALL is a count).
progress_of() {
    case "$2" in ''|0|*[!0-9]*) return 0 ;; esac
    progress $(($3 + ($4 - $3) * $1 / $2))
}
# Each file put() places moves the bar on from PB_FROM (where the payload checks leave it) to 95%.
PB_PUT=0
PB_PUTS=0
PB_FROM=10
staged() {
    PB_PUT=$((PB_PUT + 1))
    progress_of "$PB_PUT" "$PB_PUTS" "$PB_FROM" 95
    return 0
}
mount -t ext4 -o rw /emmc@android /system 2>/dev/null || :
mount -o remount,rw /emmc@android /system 2>/dev/null || :
[ -d /system/etc/.mod ] || fail "Install Walkman One first"
echo "player: expected=$PLAYER_BASE actual=$("$BB" sha256sum "$BIN/HgrmMediaPlayerApp" 2>/dev/null | "$BB" cut -d' ' -f1)"
echo "walkman-one base player: $("$BB" sha256sum "$W1_PLAYER" 2>/dev/null | "$BB" cut -d' ' -f1)"
ZX300_STATE="$(zx300_preflight "$ZX300_MARKER" "$W1_PLAYER" "$BIN/HgrmMediaPlayerApp")"
echo "target: NW-ZX300 / Walkman One for ZX300; player state: $ZX300_STATE"
case "$ZX300_STATE" in
    native) ;;
    wampy-cue) echo "note: active player has Wampy's CUE-icon byte; Patchman runs its own player and leaves this file alone" ;;
    not-zx300) fail "This package is only for the NW-ZX300 with Walkman One for ZX300; use Patchman_NW-A55 on an NW-A55" ;;
    npaudio) fail "Walkman One NPAudio mode is active; set NP=0 in CFW/settings.txt, restart, then install" ;;
    *) fail "Unsupported Walkman One player version" ;;
esac
if [ -e /system/vendor/unknown321/bin/wampy ]; then
    echo "wampy: installed; PEQ is appended to Wampy's SoundServiceFw preload. Keep Patchman's Cassette Screen off while Wampy uses HOLD."
fi
{ hash_is "$BIN/hagodaemon" "$ORIGINAL_HAGO" || known_wrapper "$BIN/hagodaemon"; } || fail "Unknown audio dispatcher; Wampy/other wrappers not supported"
{ hash_is "$BOOT" "$ORIGINAL_BOOT" || hash_is "$BOOT" "$BOOT_SHA"; } || fail "Unknown boot script"
hash_is /system/vendor/sony/lib/libMediaStoreServiceClient.so "d68beee36cbdd8987ea6e16876a1c9f66cd2936fd0d9ff048761aac64c8ebbaf" || fail "Unknown native media client"
album_mount_data || fail "Data partition unavailable"
"$BB" grep -q '^name: HgrmMediaPlayerApp$' "$CFG" || fail "Unknown app config"
"$BB" grep -Eq '^command: (HgrmMediaPlayerApp|/system/vendor/sony/bin/HgrmMediaPlayerApp|/system/vendor/sony/bin/sony-album-launch.sh)$' "$CFG" || fail "Unknown player launcher"
if [ -e "$BIN/HgrmMediaPlayerApp.album-test" ]; then
    known_player "$BIN/HgrmMediaPlayerApp.album-test" || fail "Unknown alternate player"
fi
if [ -e "$BIN/sony-album-launch.sh" ]; then
    known_launcher "$BIN/sony-album-launch.sh" || fail "Unknown launcher contents"
fi
if [ -e "$ROOT/libsony_peq.so" ]; then known_shim "$ROOT/libsony_peq.so" || fail "Unknown existing shim"; fi
if [ -e "$ROOT/sony-peq-profile" ]; then known_profile "$ROOT/sony-peq-profile" || fail "Unknown existing profile"; fi
if [ -e "$ROOT/sony-peq-ui" ]; then known_ui_helper "$ROOT/sony-peq-ui" || fail "Unknown existing ui-helper"; fi
# r36: sony-peq/preload/SoundServiceFw.so is the wrapper's per-service preload; only Patchman's DSEE Ultimate shim is replaced.
if [ -e "$ROOT/preload/SoundServiceFw.so" ]; then known_dsee "$ROOT/preload/SoundServiceFw.so" || fail "Unknown existing SoundServiceFw preload"; fi
if [ -e "$ROOT/preload/UsbMgrServiceFw.so" ]; then known_usbawake "$ROOT/preload/UsbMgrServiceFw.so" || fail "Unknown existing UsbMgrServiceFw preload"; fi
[ ! -f "$TMP/RECOVERY_REQUIRED" ] && [ ! -f "$ARCHIVE_STAGE/work/RECOVERY_REQUIRED" ] || fail "Pending recovery snapshots require review"
[ ! -L "$TMP" ] || fail "Unexpected staging symlink"
"$BB" rm -rf "$TMP" || fail "Clear previous staging directory"
[ ! -L "$ARCHIVE_STAGE" ] || fail "Unexpected archive staging symlink"
"$BB" rm -rf "$ARCHIVE_STAGE" || fail "Clear previous archive staging"
require_space /data 4096
require_space /system 49587
require_space /contents 17569
"$BB" mkdir -p "$ARCHIVE_STAGE" || fail "Archive staging directory"
ARCHIVE_READY=1
UPG="/contents/$(nvpstr ufn).UPG"
fwpchk -f "$UPG" -c -2 "$ARCHIVE_STAGE/bundle.raw" || fail "Extract bundle"
BUNDLE_HASH="$("$BB" head -c 8882783 "$ARCHIVE_STAGE/bundle.raw" | "$BB" sha256sum | "$BB" cut -d' ' -f1)"
[ "$BUNDLE_HASH" = 'a214dd7e3c6b9f5cca3d8161b6a9fa7b75ed5ef4e4cbf085bf84b21ee97d5e59' ] || fail "Bundle checksum"
STREAM_OK=0
if "$BB" head -c 8882783 "$ARCHIVE_STAGE/bundle.raw" 2>/dev/null | "$BB" tar -xzOf - queue-cache > "$ARCHIVE_STAGE/probe" 2>/dev/null; then
    hash_is "$ARCHIVE_STAGE/probe" '651027e7d13f1d5752a21c9077633b406ff1fc250a5efa6fbb616996f3f82ea3' && STREAM_OK=1
fi
"$BB" rm -f "$ARCHIVE_STAGE/probe"
CONTENTS_FREE="$(available_kib /contents)" || fail "Cannot query extraction space"
if [ "$STREAM_OK" = 1 ] && [ "$CONTENTS_FREE" -ge 45212 ]; then
    TMP=$ARCHIVE_STAGE/work
    MODE=contents
    echo "mode: contents extraction; small data partition reserved for runtime"
else
    MODE=data
    require_space /data 34200
    echo "mode: ext4 fallback; tar stdout unavailable or contents space limited"
fi
"$BB" mkdir -p "$TMP" || fail "Temporary directory"
STAGING_READY=1
if [ "$MODE" = data ]; then "$BB" chmod 700 "$TMP" || fail "Staging permissions"; fi
"$BB" mkdir -p "$TMP/files" || fail "Bundle directory"
# r41: the bundle is unpacked in one pass in both modes. Before, contents mode cut each member out
# of the bundle with its own pass (tar -xzOf, one decompression of the whole bundle per member, 128 in
# all: about three quarters of the install). The updater's busybox tar writes the members onto
# /contents (FAT) as onto ext4, with the same files and no error (checked with the updater's own
# busybox on a FAT image: it only moves their 1970 dates to 1980); put() sets every owner and mode.
"$BB" head -c 8882783 "$ARCHIVE_STAGE/bundle.raw" | "$BB" tar -xzf - -C "$TMP/files" || fail "Unpack bundle"
for member in shim profile ui-helper guard panel queue-cache log-policy goto-navigator goto-logic goto-native goto-status goto-target audio-path audio-path-labels cassette preferences tape reels wrapper boot original-daemon original-boot gate year-shim year-builder year-view year-exec year-js year-status photo-view photo-component player launcher sort-panel topbar-batteryindicator topbar-batterystate topbar-headerlayout topbar-nativebatteryicon topbar-nativeglyph topbar-playbackglyph topbar-rightcluster topbar-speakerglyph continuous-title list-search all-tracks listsearch zhuyin-js zhuyin-keyboard zhuyin-key zhuyin-tones apphook dsee i18n-tr i18n-patchman llusbdac llusbdac-ko usbdac-page usbdac-text usbdac-direct usbdac-shared screen-settings-sed covers-cache covers-pins settings-fade usbdac-setting-row info-header info-credits info-text info-version info-art keyboards-js keyboards-popup keyboards-choices keyboards-names topbar-batteryhistory keyboards-globe keyboards-globe-pressed info-wordmark pmsplash topbar-activity pmboost power-menu power-text usb-awake; do
    [ -f "$TMP/files/$member" ] || fail "Extract member: $member"
done
progress 20
"$BB" rm -f "$ARCHIVE_STAGE/bundle.raw" || fail "Release archive"
hash_is "$TMP/files/sort-panel" "15a24491245da4a4bb474efc7e58b130d7d792cc74acc77108cc6478a2126918" || fail "Payload checksum: sort-panel"
hash_is "$TMP/files/topbar-batteryindicator" "f26c3818bf77acf986237506af61cb12bf88ba664436e09092d267afee76045b" || fail "Payload checksum: topbar-batteryindicator"
hash_is "$TMP/files/topbar-batterystate" "9585951b1d517c4cfa53552d0eac85abcabd32e3381293958e85946153b0b4ae" || fail "Payload checksum: topbar-batterystate"
hash_is "$TMP/files/topbar-headerlayout" "a2dfdd2bd754335c66ba2b0cd49040b46b2fd9734809b6a6ae50d220cfa6c8af" || fail "Payload checksum: topbar-headerlayout"
hash_is "$TMP/files/topbar-nativebatteryicon" "9c8e6a71c9532c2be705340ab69c87507f677bbbc19849fe9c5e636e1932eaf6" || fail "Payload checksum: topbar-nativebatteryicon"
hash_is "$TMP/files/topbar-nativeglyph" "6c5d1ce281c85d0f3ea79e86fc693f614a05b3981df7883ecf1801f064bf20d0" || fail "Payload checksum: topbar-nativeglyph"
hash_is "$TMP/files/topbar-playbackglyph" "809f77475ba03b677aaeda6a3a70a4795cdaf8c91f32205b7a9ce7f388c0e800" || fail "Payload checksum: topbar-playbackglyph"
hash_is "$TMP/files/topbar-rightcluster" "592bafc0b89e46c82fcf685fb9f78e74f3d3ad422301d6331d4fe7677b9559a2" || fail "Payload checksum: topbar-rightcluster"
hash_is "$TMP/files/topbar-speakerglyph" "3714c03b67c2d808b35596b0bc54b4384a70ceae8da6481dacf1737d91af695c" || fail "Payload checksum: topbar-speakerglyph"
hash_is "$TMP/files/list-search" "a0c206dcf1d7d74e6ed2227462fa16b34b40d542405ecc5c2da572d713d2f553" || fail "Payload checksum: list-search"
hash_is "$TMP/files/all-tracks" "2c1482c24e2dd4ca50ada6e7cd5f21300288f71a84f7bfb9e1fbb8aca0d6b768" || fail "Payload checksum: all-tracks"
hash_is "$TMP/files/listsearch" "cb5f621a57652657d8ffe9d2c1168cd7e62d1d4dd93c60bb8bc4853e484be98a" || fail "Payload checksum: listsearch"
hash_is "$TMP/files/zhuyin-js" "7c5e63fc6901dc8227ddf4c4b3cf443c4f122e1f156b677558740cda3803134a" || fail "Payload checksum: zhuyin-js"
hash_is "$TMP/files/zhuyin-keyboard" "253313fd472ceb03276de2171129bd5b421fbf66f9c336966d1bb9ca76d7e830" || fail "Payload checksum: zhuyin-keyboard"
hash_is "$TMP/files/zhuyin-key" "0eae93be556c5fe56b71d2f51715b18f99e38bfa8f922bb62526c88cfd1822bc" || fail "Payload checksum: zhuyin-key"
hash_is "$TMP/files/keyboards-js" "03875be81a7fe06b2800d27664ca54438a4a44454decc7b7c3aa629aba225b82" || fail "Payload checksum: keyboards-js"
hash_is "$TMP/files/keyboards-popup" "c7bfc4109575c6866736d779257fa96b460545e018d98af928a111339c9b0780" || fail "Payload checksum: keyboards-popup"
hash_is "$TMP/files/keyboards-choices" "9df1230f61b8ffc3dde716d675b077ad47f23b58a445a1eacb54fa594dd0fc2d" || fail "Payload checksum: keyboards-choices"
hash_is "$TMP/files/keyboards-names" "6c654764af346b16bc64315d65c013a4e4c2fb6d169a64d012dcadc2298c2b5b" || fail "Payload checksum: keyboards-names"
hash_is "$TMP/files/keyboards-globe" "c776017d119441cb2ec924a8c02929d7d4cb91d50ca226f3a90fb2b059b520e0" || fail "Payload checksum: keyboards-globe"
hash_is "$TMP/files/keyboards-globe-pressed" "bee47de69ac64ff212fab0173d8933da7ceb4ca0b3d991651b1cd087743d062f" || fail "Payload checksum: keyboards-globe-pressed"
hash_is "$TMP/files/zhuyin-tones" "66a67dc0f78f868b6aa42e9ecaf14938241534b3763aa254ecdc518e0c29f2e4" || fail "Payload checksum: zhuyin-tones"
hash_is "$TMP/files/apphook" "e14ecd8865f197a13e1b13939e1809a0d8516da97194e308e347a81567f17d66" || fail "Payload checksum: apphook"
hash_is "$TMP/files/dsee" "5cba8c8637024d948bf0380c34218f250d86355f155961997deeda6b6a8e43b5" || fail "Payload checksum: dsee"
hash_is "$TMP/files/usb-awake" "09bd3a92caf2a22f8ad837f7aa4c8c2c1e9ea948baf7e664d93c4f010c1f9a1e" || fail "Payload checksum: usb-awake"
hash_is "$TMP/files/i18n-tr" "1eec0eca1ecc5b36285f201adc23f3a7a4e3ce85da0dd5a5cf0e5539392a3c00" || fail "Payload checksum: i18n-tr"
hash_is "$TMP/files/i18n-patchman" "5a397f75b46c16a8c858b825c06783a7343fc76cfa85fd07afc55960ada378ec" || fail "Payload checksum: i18n-patchman"
hash_is "$TMP/files/power-menu" "7b965b12d49c20d05a8140ef871389ce466b4a644fc8a1be9c0c91056a8dc153" || fail "Payload checksum: power-menu"
hash_is "$TMP/files/power-text" "5bd76ef6d990defed946c02ca64ea83dfb873585ecdd67fb6cf9e9fc102e711e" || fail "Payload checksum: power-text"
hash_is "$TMP/files/llusbdac" "ba404d19139ceadb2e84b5dfaa612c372fd6c0f7ae8c6ce20d077d08b221560d" || fail "Payload checksum: llusbdac"
hash_is "$TMP/files/llusbdac-ko" "38f3eca75cccefc8422a2e05fb244ba6d4b1ddb56b4f5f28fda1eeacf4773cbc" || fail "Payload checksum: llusbdac-ko"
hash_is "$TMP/files/usbdac-page" "9b4b1210590e4ef5813684b6de3cab20736b2f55c3c1737507114368b46746ce" || fail "Payload checksum: usbdac-page"
hash_is "$TMP/files/usbdac-text" "e3fc2ca6b10ad9449cc68bdf26919bb8fdb6b81b0ff73309ae11162c488517a7" || fail "Payload checksum: usbdac-text"
hash_is "$TMP/files/usbdac-direct" "d144c07013217ba9e3e0f2d598cced0a83dc712b6f666810ae7a3aaa672a8eb7" || fail "Payload checksum: usbdac-direct"
hash_is "$TMP/files/usbdac-shared" "fcd1d201aba8e443985d935d8da12d683769347fc278dd1c013d3c93248dee0e" || fail "Payload checksum: usbdac-shared"
hash_is "$TMP/files/usbdac-setting-row" "bc0b685207d1e56ebdfeca8f20bf6fb8b4df7eed84c0a97000b00ff97a0f22f0" || fail "Payload checksum: usbdac-setting-row"
hash_is "$TMP/files/screen-settings-sed" "f925564fecf3aa6be44c673ce315a7c010796a5a5c42e6dbd6b34541739da555" || fail "Payload checksum: screen-settings-sed"
hash_is "$TMP/files/covers-cache" "7672edc85c1a15d8576d2dd8173a3d84fd9a8c5c8442c474c05ce349eec9f203" || fail "Payload checksum: covers-cache"
hash_is "$TMP/files/covers-pins" "7c662820a76fe80d3443d80becf46792690b49f5b7b49d2a42c869e7b1970f7c" || fail "Payload checksum: covers-pins"
hash_is "$TMP/files/settings-fade" "54e857bebc649cac2e30d5b0a102aa664d0b535d52964268c8b97c90f755e478" || fail "Payload checksum: settings-fade"
hash_is "$TMP/files/info-header" "0247338e1f4dcde95981258cad7ac462651b3243ce5e7081cca1807167765cb3" || fail "Payload checksum: info-header"
hash_is "$TMP/files/info-credits" "b1ca47a4d84feafbb38f71ae289a0266b8f07cc865c7255e82bccc3ee09becfe" || fail "Payload checksum: info-credits"
hash_is "$TMP/files/info-text" "1e94d9dd3997f7e074c4985fe6798dc331b0e5691152acd4d6e6a8806cda9e6b" || fail "Payload checksum: info-text"
hash_is "$TMP/files/info-version" "1f4ecf1ec35066fbc40fbf69675fab878678e46e842994ccd3563763d02875b0" || fail "Payload checksum: info-version"
hash_is "$TMP/files/info-art" "dfe950b8654f4f2ba66e85e364c2c41a7ce028a6689cc23a4922bc4a87cb8f7c" || fail "Payload checksum: info-art"
hash_is "$TMP/files/info-wordmark" "5bf02a6654e65c595d109711b15fc8a317275f7af467d1933c8e888380292a03" || fail "Payload checksum: info-wordmark"
hash_is "$TMP/files/topbar-batteryhistory" "f456749e77b8a4bf6b41b76c18dd091213562fa5ff6d5880c516f9a49ceed5bd" || fail "Payload checksum: topbar-batteryhistory"
hash_is "$TMP/files/pmsplash" "9749e92e8c37226b6c050b8aa1c1d325cf1fe2266e6d28eb7ec5b8cd1433a951" || fail "Payload checksum: pmsplash"
hash_is "$TMP/files/topbar-activity" "9cd18ebf3b7bd79b9e4eccf6d9ff88e0f598efffc964d2355f7b761921478158" || fail "Payload checksum: topbar-activity"
hash_is "$TMP/files/pmboost" "4a72b1a9e7a06f460e0db8081e6ff602b95eed004f48fe2610dfd385f141fdc9" || fail "Payload checksum: pmboost"
hash_is "$TMP/files/shim" "587e7b085fca1e4f6ab5e99e76bf29cde5a6c3e13029b9d1b4097ee87a93aaec" || fail "Payload checksum: shim"
hash_is "$TMP/files/profile" "6c8b23b3cd649856f2b8bb778e8ad69cb5291d406079c4f754ab0b62eb15d79e" || fail "Payload checksum: profile"
hash_is "$TMP/files/ui-helper" "e42373ba09d8e93003518ea356c84392900ef4ca58352b381e2d1d5d9d067284" || fail "Payload checksum: ui-helper"
hash_is "$TMP/files/guard" "c30f7e1df27560d79a0d10a22fe09fedbecc994aad1e720fe2309cecfe43716a" || fail "Payload checksum: guard"
hash_is "$TMP/files/panel" "193f65160f1be89a7dce0026ff6153bd0cd5d51a6b2af2bc76aefe8e57e7efdf" || fail "Payload checksum: panel"
hash_is "$TMP/files/queue-cache" "651027e7d13f1d5752a21c9077633b406ff1fc250a5efa6fbb616996f3f82ea3" || fail "Payload checksum: queue-cache"
hash_is "$TMP/files/log-policy" "da3b09419a6acce3e513ffa6e3591f7f9aff92adf7b285f1ad1e54e8a56649d7" || fail "Payload checksum: log-policy"
hash_is "$TMP/files/goto-navigator" "6a00eb657b65bef78302d33f4eb62be31ccf29be60a965d5c843889f1849b147" || fail "Payload checksum: goto-navigator"
hash_is "$TMP/files/goto-logic" "154ef0af9f800570e840e5c94e918d719b37b703d959a6ba8b321d65596cdfde" || fail "Payload checksum: goto-logic"
hash_is "$TMP/files/goto-native" "a1a79f681cbf12d4f416db4a2df2b782ab95a3d43dfc43ff775f0b9ee177de3f" || fail "Payload checksum: goto-native"
hash_is "$TMP/files/goto-status" "367fdf9d213b882cebc499fdd7a7a1b9deb5ae78b6873127d9a3db9b228592f6" || fail "Payload checksum: goto-status"
hash_is "$TMP/files/goto-target" "ba3e334a06ad58c2dff9c930e8835791c47902d1a9d5466d09603b706328a45d" || fail "Payload checksum: goto-target"
hash_is "$TMP/files/audio-path" "209a35f8d30a4a6e8843db67621de23bab650eaac48c9e7fe97ea3e6e999eb46" || fail "Payload checksum: audio-path"
hash_is "$TMP/files/audio-path-labels" "a929a8dc9881363090103141176ab2a7a44cd385ca6eb511246426f3ce4fccea" || fail "Payload checksum: audio-path-labels"
hash_is "$TMP/files/cassette" "703280ff616da59ded809cc4403cb86ec7853d2b223c6066deb7cfd9af2b3c33" || fail "Payload checksum: cassette"
hash_is "$TMP/files/preferences" "7affb5f939a28adbf6c8c3ac1a2daa081cf45d5826c152fc26f7fc4ae9ac5554" || fail "Payload checksum: preferences"
hash_is "$TMP/files/tape" "24b832295153a5891d9fe5ea8358de3d43844330457a81e9068b19aad35bfb36" || fail "Payload checksum: tape"
hash_is "$TMP/files/reels" "3b1091e96145b7f78d8a5b73acadc03931ebdef19fc28d3d6b4c5c1baebbfda4" || fail "Payload checksum: reels"
hash_is "$TMP/files/wrapper" "b4d7fa12b72be559f628b077fc8286d6377f177d268f01965649c21070a91dce" || fail "Payload checksum: wrapper"
hash_is "$TMP/files/boot" "80a34a619b77165ba66018cc845c7f0ba24b21774caab303c2264c2b4bf9323c" || fail "Payload checksum: boot"
hash_is "$TMP/files/original-daemon" "fe4adf07775dc447c18a22a63fb0b59168cce9159bfc509d122ae3d991248a85" || fail "Payload checksum: original-daemon"
hash_is "$TMP/files/original-boot" "7675f7d234b0abadf2909f2e9a274d51fe1d02620d776c4ac6d2ce865ecac358" || fail "Payload checksum: original-boot"
hash_is "$TMP/files/gate" "376310df505b7c2089d915607da45fabd871dea10972915bbc9d3d50846a40cd" || fail "Payload checksum: gate"
hash_is "$TMP/files/continuous-title" "f9fa5582fbdc7ca0a0069f356b714a68b667571e861f6496f5ba15898e1de64f" || fail "Payload checksum: continuous-title"
hash_is "$TMP/files/player" "d6fe8ecb83cb5fafd638ce05abaace86c42cf63d60afdc3582800458a16da4d7" || fail "Payload checksum: player"
hash_is "$TMP/files/launcher" "f72e6ef86a8f6d8e7e1dd577748d738522ff3afad55e48567658adb55378667e" || fail "Payload checksum: launcher"

hash_is "$TMP/files/year-shim" "040959258496cc36aece0473561a6d1533a9666de9d142aed0f6c2a5e7b25ed6" || fail "Payload checksum: year-shim"
hash_is "$TMP/files/year-builder" "a5d998ff8985d30a963690c37a2c25c6cbcb81a6ec5e20dc4ede4ff312e1a240" || fail "Payload checksum: year-builder"
hash_is "$TMP/files/year-view" "4191ba543f5172e1a577625002e951654e2a7bf606801d7c7a59d526ab15e0d8" || fail "Payload checksum: year-view"
hash_is "$TMP/files/year-exec" "5be6786d5ce459646ed0c393d6f4b2dbcd4750ce1fbc5c5970dbf9b1f2e7118c" || fail "Payload checksum: year-exec"
hash_is "$TMP/files/year-js" "11749fa796d1aaeadc7b2c4ecdf12b8fdf7f7fab69af7cc7b25c5cccc42cddd8" || fail "Payload checksum: year-js"
hash_is "$TMP/files/year-status" "7919ecd8cc34fa7a9f9aef73a9c0144d4c5ad79d169ed59d80eb395e4ed4b75a" || fail "Payload checksum: year-status"

hash_is "$TMP/files/photo-view" "f59746d0694afdb3b17557c3d80b49f81901e62c605fb6a22003858dda8385b5" || fail "Payload checksum: photo-view"
hash_is "$TMP/files/photo-component" "67f98364331017c2850d49ce3a4783e68369b38f6c6d215131983dcc02d43f02" || fail "Payload checksum: photo-component"

# r41: the payload checked, the bar moves on; from there each put() takes it towards 95%.
progress $((PB_AT + 5))
PB_FROM=$PB_AT
PB_PUTS=$("$BB" grep -c '^ *put "\$TMP/' "$0" 2>/dev/null)

# Locate the native config, rather than saving a previously modified command.
CFG_HASH="$("$BB" cat "$PM/backup/appcfg.sha256" 2>/dev/null)"
if native_config "$PM/backup/appcfg" && hash_is "$PM/backup/appcfg" "$CFG_HASH"; then
    CONFIG_SOURCE=$PM/backup/appcfg
elif native_config "$CFG"; then
    CONFIG_SOURCE=$CFG
elif native_config /data/sony-album-test/original.appcfg; then
    CONFIG_SOURCE=/data/sony-album-test/original.appcfg
else
    fail "Original Walkman One config backup unavailable"
fi
"$BB" cp "$CFG" "$TMP/before-config" || fail "Config snapshot"
"$BB" cp "$BIN/hagodaemon" "$TMP/before-daemon" || fail "Daemon snapshot"
"$BB" cp "$BOOT" "$TMP/before-boot" || fail "Boot snapshot"
if backend_snapshot; then
    BACKEND_SNAPSHOT=1
else
    for f in $BACKEND_FILES; do "$BB" rm -f "$ROOT/$f.peq-before"; done
    echo "WARN: PEQ backend snapshot unavailable; a failed install leaves PEQ off until it is installed again"
fi
"$BB" cp "$CONFIG_SOURCE" "$TMP/native-config" || fail "Native config snapshot"
"$BB" sed 's|^command:.*$|command: /system/vendor/sony/bin/sony-album-launch.sh|' "$TMP/native-config" > "$TMP/config" || fail "Prepare config"
"$BB" mkdir -p "$PM/backup" "$ROOT/backup" "$ROOT/preload" "$ROOT/ui" "$ROOT/ui/i18n" /system/vendor/sony-cassette/assets "$STATE/runtime" "$STATE/state" /data/sony-album-test/run /contents/PEQ || fail "Installation directories"
"$BB" chmod 755 "$PM" "$PM/backup" "$ROOT" "$ROOT/backup" "$ROOT/preload" "$ROOT/ui" "$ROOT/ui/i18n" /system/vendor/sony-cassette "$STATE" /data/sony-album-test || fail "Directory permissions"
"$BB" chmod 755 /system/vendor/sony-cassette/assets || fail "Asset permissions"
"$BB" chmod 777 "$STATE/runtime" "$STATE/state" /data/sony-album-test/run || fail "Runtime permissions"
put "$TMP/native-config" "$PM/backup/appcfg" 644 || fail "Native config backup"
"$BB" sha256sum "$PM/backup/appcfg" | "$BB" cut -d' ' -f1 > "$TMP/config.sha256" || fail "Config backup receipt"
put "$TMP/config.sha256" "$PM/backup/appcfg.sha256" 644 || fail "Save config receipt"
put "$TMP/files/original-daemon" "$PM/backup/hagodaemon" 755 0:2000 || fail "Native daemon backup"
put "$TMP/files/original-boot" "$PM/backup/bootswitcher.sh" 755 || fail "Native boot backup"

MUTATED=1
"$BB" mkdir -p /contents/ARTIST-PHOTOS || fail "Artist photo folder"
"$BB" mkdir -p "$PM/native-years" || fail "Artist photo UI directory"
"$BB" chmod 755 "$PM/native-years" || fail "Native library UI permissions"
put "$TMP/files/photo-view" "$PM/native-years/Artists.qml" 644 || fail "Stage photo-view"
put "$TMP/files/photo-component" "$PM/native-years/ArtistPhoto.qml" 644 || fail "Stage photo-component"
"$BB" mkdir -p "$PM/native-years" || fail "Native year UI directory"
put "$TMP/files/year-shim" "$PM/libalbum_years.so" 755 || fail "Stage year-shim"
put "$TMP/files/year-builder" "$PM/album-year-cache" 755 || fail "Stage year-builder"
put "$TMP/files/year-view" "$PM/native-years/ArtistAlbums.qml" 644 || fail "Stage year-view"
put "$TMP/files/year-exec" "$PM/exec-native-years" 755 || fail "Stage year-exec"
put "$TMP/files/year-js" "$STATE/runtime/AlbumYearCache.js" 666 || fail "Stage year-js"
put "$TMP/files/year-status" "$STATE/runtime/album-native-years.log" 666 || fail "Stage year-status"
trap 'fail interrupted' HUP INT TERM
put "$TMP/files/shim" "$ROOT/libsony_peq.so" 755 || fail "Stage shim"
put "$TMP/files/profile" "$ROOT/sony-peq-profile" 755 || fail "Stage profile"
put "$TMP/files/ui-helper" "$ROOT/sony-peq-ui" 755 || fail "Stage ui-helper"
put "$TMP/files/guard" "$ROOT/boot.sh" 755 || fail "Stage guard"
put "$TMP/files/sort-panel" "$ROOT/ui/SortingOptions.qml" 644 || fail "Stage sorting panel"
"$BB" mkdir -p "$ROOT/ui/topbar" || fail "Top bar directory"
"$BB" chmod 755 "$ROOT/ui/topbar" || fail "Top bar permissions"
put "$TMP/files/topbar-batteryindicator" "$ROOT/ui/topbar/BatteryIndicator.qml" 644 || fail "Stage topbar-batteryindicator"
put "$TMP/files/topbar-batterystate" "$ROOT/ui/topbar/BatteryState.qml" 644 || fail "Stage topbar-batterystate"
# r41: the battery percentage's shared state and learner (one per engine, BatteryState.qml).
put "$TMP/files/topbar-batteryhistory" "$ROOT/ui/topbar/BatteryHistory.js" 644 || fail "Stage topbar-batteryhistory"
# r42: Sony's processing mark (the library being updated) beside the other status icons.
put "$TMP/files/topbar-activity" "$ROOT/ui/topbar/ActivityMark.qml" 644 || fail "Stage topbar-activity"
put "$TMP/files/topbar-headerlayout" "$ROOT/ui/topbar/HeaderLayout.js" 644 || fail "Stage topbar-headerlayout"
put "$TMP/files/topbar-nativebatteryicon" "$ROOT/ui/topbar/NativeBatteryIcon.qml" 644 || fail "Stage topbar-nativebatteryicon"
put "$TMP/files/topbar-nativeglyph" "$ROOT/ui/topbar/NativeGlyph.qml" 644 || fail "Stage topbar-nativeglyph"
put "$TMP/files/topbar-playbackglyph" "$ROOT/ui/topbar/PlaybackGlyph.qml" 644 || fail "Stage topbar-playbackglyph"
put "$TMP/files/topbar-rightcluster" "$ROOT/ui/topbar/RightCluster.qml" 644 || fail "Stage topbar-rightcluster"
put "$TMP/files/topbar-speakerglyph" "$ROOT/ui/topbar/SpeakerGlyph.qml" 644 || fail "Stage topbar-speakerglyph"
put "$TMP/files/panel" "$ROOT/ui/PeqPanel.qml" 644 || fail "Stage panel"
put "$TMP/files/queue-cache" "$ROOT/ui/QueueCache.js" 644 || fail "Stage queue-cache"
put "$TMP/files/log-policy" "$PM/log-policy.sh" 644 || fail "Stage log-policy"
put "$TMP/files/goto-navigator" "$ROOT/ui/GoToNavigator_v11.qml" 644 || fail "Stage goto-navigator"
put "$TMP/files/goto-logic" "$ROOT/ui/GoToLogic_v11.js" 644 || fail "Stage goto-logic"
put "$TMP/files/goto-native" "$ROOT/ui/GoToNative_v11.js" 644 || fail "Stage goto-native"
put "$TMP/files/goto-status" "$STATE/runtime/goto-navigation-b6.json" 666 || fail "Stage goto-status"
put "$TMP/files/goto-target" "$PM/goto-target" 755 || fail "Stage goto-target"
put "$TMP/files/audio-path" "$ROOT/ui/AudioPath.qml" 644 || fail "Stage audio-path"
put "$TMP/files/audio-path-labels" "$ROOT/ui/AudioPathLabels.js" 644 || fail "Stage audio-path-labels"
put "$TMP/files/cassette" "/system/vendor/sony-cassette/Cassette.qml" 644 || fail "Stage cassette"
put "$TMP/files/preferences" "/system/vendor/sony-cassette/CassettePreferences.qml" 644 || fail "Stage preferences"
put "$TMP/files/tape" "/system/vendor/sony-cassette/assets/tape.png" 644 || fail "Stage tape"
put "$TMP/files/reels" "/system/vendor/sony-cassette/assets/reels.png" 644 || fail "Stage reels"
put "$TMP/files/continuous-title" "$ROOT/ui/ContinuousTitle.qml" 644 || fail "Stage continuous title"
"$BB" mkdir -p "$ROOT/ui/search" || fail "Search directory"
"$BB" chmod 755 "$ROOT/ui/search" || fail "Search directory permissions"
put "$TMP/files/list-search" "$ROOT/ui/search/ListSearch.qml" 644 || fail "Stage list-search"
put "$TMP/files/all-tracks" "$ROOT/ui/search/AllTracks.qml" 644 || fail "Stage all-tracks"
put "$TMP/files/zhuyin-js" "$ROOT/ui/search/Zhuyin.js" 644 || fail "Stage zhuyin-js"
put "$TMP/files/zhuyin-keyboard" "$ROOT/ui/search/ZhuyinKeyboard.qml" 644 || fail "Stage zhuyin-keyboard"
put "$TMP/files/zhuyin-key" "$ROOT/ui/search/ZhuyinKey.qml" 644 || fail "Stage zhuyin-key"
put "$TMP/files/keyboards-js" "$ROOT/ui/search/Keyboards.js" 644 || fail "Stage keyboards-js"
put "$TMP/files/keyboards-popup" "$ROOT/ui/search/PopupKeyboards.qml" 644 || fail "Stage keyboards-popup"
put "$TMP/files/keyboards-choices" "$ROOT/ui/search/KeyboardChoices.qml" 644 || fail "Stage keyboards-choices"
put "$TMP/files/keyboards-names" "$ROOT/ui/search/KeyboardNames.qml" 644 || fail "Stage keyboards-names"
"$BB" mkdir -p "$ROOT/ui/search/images" || fail "Search images directory"
"$BB" chmod 755 "$ROOT/ui/search/images" || fail "Search images directory permissions"
put "$TMP/files/keyboards-globe" "$ROOT/ui/search/images/globe_normal.png" 644 || fail "Stage keyboards-globe"
put "$TMP/files/keyboards-globe-pressed" "$ROOT/ui/search/images/globe_pressed.png" 644 || fail "Stage keyboards-globe-pressed"
put "$TMP/files/listsearch" "$PM/listsearch" 755 || fail "Stage listsearch"
put "$TMP/files/zhuyin-tones" "$PM/zhuyin-tones.bin" 644 || fail "Stage zhuyin-tones"
# NW-ZX300 port r28: the hook the launcher preloads into the modified player.
put "$TMP/files/apphook" "$PM/libpm_apphook.so" 644 || fail "Stage apphook"
# Nextman Lite: no DSEE. The shim the hagodaemon wrapper preloads into SoundServiceFw refuses Sony's
# DSEE HX every track (native/dseeoff.cpp; its row in Sound Settings is hidden).
put "$TMP/files/dsee" "$ROOT/preload/SoundServiceFw.so" 644 || fail "Stage dsee"
# Awake while a computer is connected (r27's, from netplayd before): preloaded by the hagodaemon
# wrapper into Sony's USB system daemon, UsbMgrServiceFw (native/usbawake.cpp).
put "$TMP/files/usb-awake" "$ROOT/preload/UsbMgrServiceFw.so" 644 || fail "Stage usb-awake"
# NW-ZX300 port r36: Patchman's text in Sony's language (English, Traditional Chinese, Japanese).
put "$TMP/files/i18n-tr" "$ROOT/ui/i18n/Tr.js" 644 || fail "Stage i18n-tr"
put "$TMP/files/i18n-patchman" "$ROOT/ui/i18n/PatchmanText.js" 644 || fail "Stage i18n-patchman"
# r42: the power menu (Restart, Power off), loaded by Sony's main window over its dialog layer.
"$BB" mkdir -p "$ROOT/ui/power" || fail "Power menu directory"
"$BB" chmod 755 "$ROOT/ui/power" || fail "Power menu directory permissions"
put "$TMP/files/power-menu" "$ROOT/ui/power/PowerMenu.qml" 644 || fail "Stage power-menu"
put "$TMP/files/power-text" "$ROOT/ui/power/PowerText.js" 644 || fail "Stage power-text"
# r42: pmsplash, which makes the Nextman boot splash from Walkman One's own LOGO partition (below).
put "$TMP/files/pmsplash" "$PM/pmsplash" 755 || fail "Stage pmsplash"
# r40: llusbdac, the USB DAC path (its loader setuid root, run by the player's group only), and
# the USB DAC screen's parts.
put "$TMP/files/llusbdac" "$PM/llusbdac" 4750 0:100 || fail "Stage llusbdac"
put "$TMP/files/llusbdac-ko" "$PM/llusbdac.ko" 644 || fail "Stage llusbdac-ko"
# r42: pmboost, the CPU at its top speed while the screen is touched (setuid root, run by the player's
# group only; it reads the touch panel and leaves root at once).
put "$TMP/files/pmboost" "$PM/pmboost" 4750 0:100 || fail "Stage pmboost"
"$BB" mkdir -p "$ROOT/ui/usbdac" || fail "USB DAC directory"
"$BB" chmod 755 "$ROOT/ui/usbdac" || fail "USB DAC directory permissions"
put "$TMP/files/usbdac-page" "$ROOT/ui/usbdac/UsbDacPage.qml" 644 || fail "Stage usbdac-page"
put "$TMP/files/usbdac-text" "$ROOT/ui/usbdac/UsbDacText.js" 644 || fail "Stage usbdac-text"
put "$TMP/files/usbdac-direct" "$ROOT/ui/usbdac/UsbDacDirect.qml" 644 || fail "Stage usbdac-direct"
put "$TMP/files/usbdac-shared" "$ROOT/ui/usbdac/UsbDacShared.js" 644 || fail "Stage usbdac-shared"
put "$TMP/files/usbdac-setting-row" "$ROOT/ui/usbdac/UsbDacSettingRow.qml" 644 || fail "Stage usbdac-setting-row"
# r41: Sony's album pictures kept decoded across library visits (ui/covers), and Sony's own
# Settings transition for Patchman's pages in Settings (ui/settings).
"$BB" mkdir -p "$ROOT/ui/covers" || fail "Covers directory"
"$BB" chmod 755 "$ROOT/ui/covers" || fail "Covers directory permissions"
put "$TMP/files/covers-cache" "$ROOT/ui/covers/CoverCache.qml" 644 || fail "Stage covers-cache"
put "$TMP/files/covers-pins" "$ROOT/ui/covers/CoverPins.js" 644 || fail "Stage covers-pins"
"$BB" mkdir -p "$ROOT/ui/settings" || fail "Settings directory"
"$BB" chmod 755 "$ROOT/ui/settings" || fail "Settings directory permissions"
put "$TMP/files/settings-fade" "$ROOT/ui/settings/PanelFade.qml" 644 || fail "Stage settings-fade"
# r41: Settings > Device information: the header and the credits (ui/info).
"$BB" mkdir -p "$ROOT/ui/info/images" || fail "Device information directory"
"$BB" chmod 755 "$ROOT/ui/info" "$ROOT/ui/info/images" || fail "Device information directory permissions"
put "$TMP/files/info-header" "$ROOT/ui/info/InfoHeader.qml" 644 || fail "Stage info-header"
put "$TMP/files/info-credits" "$ROOT/ui/info/InfoCredits.qml" 644 || fail "Stage info-credits"
put "$TMP/files/info-text" "$ROOT/ui/info/InfoText.js" 644 || fail "Stage info-text"
put "$TMP/files/info-version" "$ROOT/ui/info/InfoVersion.js" 644 || fail "Stage info-version"
put "$TMP/files/info-art" "$ROOT/ui/info/images/zx300_line.png" 644 || fail "Stage info-art"
put "$TMP/files/info-wordmark" "$ROOT/ui/info/images/nextman_wordmark.png" 644 || fail "Stage info-wordmark"
# Nextman Lite over Nextman: what Nextman installed that Lite does not have goes, the setuid Wi-Fi daemon,
# the ZX500's DSEE files, the saved Wi-Fi networks (their passwords) and the YouTube sign-in included.
for f in wifid netplayd qjs btrx sstrack pmlevel; do "$BB" rm -f "$PM/$f"; done
"$BB" rm -rf "$PM/wifi" "$PM/yt-solver" "$PM/dsee" "$ROOT/ui/net" "$ROOT/ui/wifi" "$ROOT/ui/dsee" "$ROOT/ui/btrx" /data/sony-peq/wifi /contents/.nextman-cache
"$BB" rm -f "$ROOT/ui/topbar/DseeBadge.qml" "$ROOT/ui/topbar/WifiGlyph.qml" "$ROOT/ui/topbar"/dsee-*.png
"$BB" rm -rf "$STATE/runtime/youtube-session" "$STATE/runtime/youtube-session.tmp" "$STATE/runtime/yt-player" "$STATE/runtime/ytm-library.json" "$STATE/runtime/ytm-library.json.tmp"
"$BB" rm -f "$STATE/runtime/net-home.json" "$STATE/runtime/net-home.json.tmp" "$STATE/runtime/netplay.conf" "$STATE/runtime/home-tiles.json" "$STATE/runtime/dsee-ultimate.txt" "$STATE/runtime/bt-effects.txt" "$STATE/runtime/btrx.json" "$STATE/runtime/btrx.lock"
# A reinstall lets the loader try again after a load that did not finish (llusbdac.failed blocks it until then).
"$BB" rm -f "$STATE/llusbdac.failed" "$STATE/llusbdac.loading" || echo "WARN: llusbdac load marks not cleared"
# r40: Sony's screen table gains SettingTop on its player's eight sound pages, so Settings opens from
# them directly; Lite: and DSEE HX's slots show DC Phase Linearizer. Only Sony's own table is edited
# (owner and mode kept): Sony's copy stays as .pm-orig for remove.sh; over an older edit of it
# (Nextman's, or the first Lite build's) Lite's is made from that copy. Any other table is left alone.
put "$TMP/files/screen-settings-sed" "$PM/ScreenSettings-settingtop.sed" 644 || fail "Stage screen-settings-sed"
SCREENS=$BIN/ScreenSettings.json
SCREENS_SONY=c090631ef9e333dfbab65717969316804380cb01253ec36b9bc0566249c4cc57
SCREENS_NEXTMAN=2e5d73b290741298d287f8baba481716db794639c4a066f8ecf170fb5525574d
SCREENS_LITE1=758f97c951b0156d5d97e9000660f7099a3227a1e63d52b6dd1c4ee20bbdf46f
SCREENS_PM=240ed23943840c562779cd55158b354dcd8481f0847c4e6c6f486eb875fcc7df
SCREENS_FROM=
if hash_is "$SCREENS" "$SCREENS_SONY"; then
    if hash_is "$SCREENS.pm-orig" "$SCREENS_SONY" || "$BB" cp -p "$SCREENS" "$SCREENS.pm-orig"; then
        SCREENS_FROM=$SCREENS
    else
        echo "WARN: Sony's screen table not backed up"
    fi
elif { hash_is "$SCREENS" "$SCREENS_NEXTMAN" || hash_is "$SCREENS" "$SCREENS_LITE1"; } &&
     hash_is "$SCREENS.pm-orig" "$SCREENS_SONY"; then
    SCREENS_FROM=$SCREENS.pm-orig
fi
if [ -n "$SCREENS_FROM" ]; then
    if "$BB" cp -p "$SCREENS" "$SCREENS.peq-tmp" &&
       "$BB" sed -f "$PM/ScreenSettings-settingtop.sed" "$SCREENS_FROM" > "$SCREENS.peq-tmp" &&
       hash_is "$SCREENS.peq-tmp" "$SCREENS_PM" &&
       "$BB" mv -f "$SCREENS.peq-tmp" "$SCREENS"; then
        echo "screens: Settings on the player's sound pages, DC Phase Linearizer in DSEE HX's place"
    else
        "$BB" rm -f "$SCREENS.peq-tmp"
        echo "WARN: screen table left unchanged"
    fi
elif hash_is "$SCREENS" "$SCREENS_PM"; then
    echo "screens: already Nextman Lite's"
elif ! hash_is "$SCREENS" "$SCREENS_SONY"; then
    echo "WARN: unknown screen table left unchanged"
fi
put "$TMP/files/player" "$BIN/HgrmMediaPlayerApp.album-test" 755 || fail "Stage player"
put "$TMP/files/launcher" "$BIN/sony-album-launch.sh" 755 || fail "Stage launcher"
put "$TMP/files/original-daemon" "$BIN/hagodaemon.peq-original" 755 0:2000 || fail "Audio recovery binary"
put "$TMP/files/original-boot" "$ROOT/backup/bootswitcher.sh" 755 || fail "Audio recovery boot script"
if [ ! -e '/contents/PEQ/Truthear Gate PEQ.txt' ]; then
    put "$TMP/files/gate" '/contents/PEQ/Truthear Gate PEQ.txt' 644 || fail "Example profile"
fi
if [ ! -e /contents/PEQ/active.txt ]; then
    echo off > /contents/PEQ/active.txt || fail "Default PEQ selection"
fi
if [ ! -e "$STATE/runtime/album-sort.txt" ]; then
    echo newest > "$STATE/runtime/album-sort.txt" || fail "Default album sorting"
fi
"$BB" chmod 666 "$STATE/runtime/album-sort.txt" || fail "Sorting preference permissions"
if [ ! -e "$STATE/runtime/cassette-enabled.txt" ]; then
    echo off > "$STATE/runtime/cassette-enabled.txt" || fail "Default cassette selection"
fi
"$BB" chmod 666 "$STATE/runtime/cassette-enabled.txt" || fail "Cassette preference permissions"

if [ "$("$BB" cat "$STATE/confirmed" 2>/dev/null)" = "$BUILD_ID" ] && [ ! -f "$STATE/off" ]; then
    echo "Preserved verified PEQ backend state"
else
    "$BB" rm -f "$STATE/off" "$STATE/pending" "$STATE/confirmed" "$STATE/current-boot" "$STATE/state/mono_shim_boots" "$STATE/runtime/cinder_mono_shim" "$STATE/runtime/cinder_hpeq"
    echo "$BUILD_ID" > "$STATE/armed" || fail "Arm audio trial"
    echo "Patchman installed; first audio trial pending" > "$STATE/status" || fail "Audio status write"
fi
echo "$BUILD_ID" > "$STATE/armed" || fail "Record audio build"
put "$TMP/files/boot" "$BOOT" 755 || fail "Recovery hook activation"
put "$TMP/files/wrapper" "$BIN/hagodaemon" 755 0:2000 || fail "Audio dispatcher activation"
put "$TMP/config" "$CFG" 644 || fail "Player config activation"
"$BB" sha256sum "$CFG" | "$BB" cut -d' ' -f1 > "$PM/installed-config.sha256" || fail "Installed config receipt"
echo "Nextman Lite, Patchman v1.5.1 (NW-ZX300 port r42-lite1)" > "$PM/version.txt" || fail "Version receipt"
MUTATED=0
BACKEND_SNAPSHOT=0
for f in $BACKEND_FILES; do "$BB" rm -f "$ROOT/$f.peq-before" || echo "WARN: could not remove $ROOT/$f.peq-before"; done
"$BB" rm -f /system/vendor/sony-peq/ui/QueueDiagnostic.qml /data/sony-peq/runtime/queue-diagnostic.json /data/sony-peq/runtime/queue-root.json /data/sony-peq/runtime/queue-component.json /contents/sony_queue_diagnostic.json /contents/sony_queue_root.json /contents/sony_queue_component.json /contents/sony_queue_launcher.txt || echo "WARN: diagnostic cleanup incomplete"
# r42: boot splash.
# The bootloader's LOGO partition (mmcblk0p12; image 0 is the boot splash) gets the Nextman splash,
# which pmsplash makes on the player from Walkman One's own partition (nothing of Sony's ships).
# (install.sh runs in Sony's updater, the recovery ramdisk with glibc 2.19: pmsplash needs only its libc and libm,
# and runs with LD_LIBRARY_PATH=/lib. The updater's own is /system/lib first, and the ramdisk's ld.so.preload
# (libc_stubs.so, which needs liblog.so) then took the system image's liblog.so, which needs libcxxrt: every
# program started so failed to load, as pmsplash did in the first r42 builds.)
# Walkman One's partition is kept in $PM/backup/logo-p12 (hash-checked) before anything is written;
# $PM/backup/logo-p12.made holds the sha256 of what was written (recorded before writing, so Remove
# also undoes an interrupted write). A reinstall makes the splash again from the backup and writes it
# only if it changed. The partition is read back after writing; on a mismatch Walkman One's is written
# back. A partition that is neither Walkman One's nor Patchman's is left as it is. Nothing here fails
# the install except Walkman One's partition not reading back after a failed write.
LOGO_DEV=/dev/block/mmcblk0p12
LOGO_W1=069dd51080d5dc16b3f764710953c1709fc1600190766a3b882df5091e88076e
logo_sha() { "$BB" dd if="$LOGO_DEV" bs=4096 count=768 2>/dev/null | "$BB" sha256sum | "$BB" cut -d' ' -f1; }
LOGO_NOW="$(logo_sha)"
LOGO_SRC=""
if [ "$LOGO_NOW" = "$LOGO_W1" ]; then
    LOGO_SRC="$LOGO_DEV"
elif hash_is "$PM/backup/logo-p12" "$LOGO_W1" && [ "$LOGO_NOW" = "$("$BB" cat "$PM/backup/logo-p12.made" 2>/dev/null)" ]; then
    LOGO_SRC="$PM/backup/logo-p12"
else
    echo "WARN: boot splash is not Walkman One's; left as it is"
fi
if [ -n "$LOGO_SRC" ] && LOGO_NEW="$(LD_LIBRARY_PATH=/lib "$PM/pmsplash" "$LOGO_SRC" "$TMP/logo-p12.new")" && hash_is "$TMP/logo-p12.new" "$LOGO_NEW"; then
    if [ "$LOGO_NEW" = "$LOGO_NOW" ]; then
        echo "state: boot splash already Nextman's"
    else
        LOGO_OK=1
        if [ "$LOGO_SRC" = "$LOGO_DEV" ]; then
            if [ "$(available_kib /system 2>/dev/null || echo 0)" -ge 3200 ] 2>/dev/null; then
                "$BB" dd if="$LOGO_DEV" of="$PM/backup/logo-p12.peq-tmp" bs=4096 count=768 2>/dev/null
                if hash_is "$PM/backup/logo-p12.peq-tmp" "$LOGO_W1" && "$BB" mv -f "$PM/backup/logo-p12.peq-tmp" "$PM/backup/logo-p12"; then :
                else "$BB" rm -f "$PM/backup/logo-p12.peq-tmp"; LOGO_OK=0; echo "WARN: boot splash backup failed; Walkman One's kept"; fi
            else
                LOGO_OK=0; echo "WARN: no room on /system for the boot splash backup (3 MB); Walkman One's kept"
            fi
        fi
        if [ "$LOGO_OK" = 1 ]; then
            echo "$LOGO_NEW" > "$PM/backup/logo-p12.made"
            sync
            "$BB" dd if="$TMP/logo-p12.new" of="$LOGO_DEV" bs=4096 conv=notrunc 2>/dev/null
            sync
            if [ "$(logo_sha)" = "$LOGO_NEW" ]; then
                echo "state: boot splash written ($LOGO_NEW)"
            else
                "$BB" dd if="$PM/backup/logo-p12" of="$LOGO_DEV" bs=4096 conv=notrunc 2>/dev/null
                sync
                [ "$(logo_sha)" = "$LOGO_W1" ] || fail "Boot splash: Walkman One's could not be written back"
                "$BB" rm -f "$PM/backup/logo-p12.made"
                echo "WARN: boot splash not written; Walkman One's kept"
            fi
        fi
    fi
elif [ -n "$LOGO_SRC" ]; then
    echo "WARN: pmsplash could not make the boot splash; left as it is"
fi
"$BB" rm -f "$TMP/logo-p12.new" "$TMP/logo-p12.new.tmp"
"$BB" rm -rf "$TMP" || echo "WARN: could not remove staging files"
"$BB" rm -rf "$ARCHIVE_STAGE" || echo "WARN: could not remove archive staging"
sync
echo "SUCCESS: Patchman full installer completed on NW-ZX300; existing profiles and preferences preserved"
echo "First cable-free start: play wired PCM/FLAC audio before restarting again; USB boots defer this check"
progress 100
pb_wait
