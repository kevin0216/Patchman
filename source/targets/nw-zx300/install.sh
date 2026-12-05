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

known_nfcemu() {
  # r43: the card emulator's shim (libpm_nfcemu.so, preloaded into NfcService): any build of it, a
  # release's or a local one, by its own soname inside (Sony ships no preload/NfcService.so)
  [ -f "$1" ] && "$BB" grep -q 'libpm_nfcemu\.so' "$1" 2>/dev/null
}

known_usbawake() {
  hash_is "$1" "09bd3a92caf2a22f8ad837f7aa4c8c2c1e9ea948baf7e664d93c4f010c1f9a1e" && return 0
  return 1
}

known_dsee() {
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
  hash_is "$1" "40bac9719a777e033053839a0ba3c90b0b23f8521408027c1f88b93d6f1ed929" && return 0
  hash_is "$1" "82108666a9bc009625413d57ccb5b1fd118c1636ce5f1665fe64f591fe92b0ea" && return 0
  hash_is "$1" "6e0131562518d21768fe424e1f331d9de35e9a0997a9e4a19c6a873bb3fb961a" && return 0
  hash_is "$1" "b35aece30a80de8bacd706450030a2670ac51e2cd3c5bf2a8d00a4496422f68d" && return 0
  hash_is "$1" "5a6dde02b9c3c642d5c38c23225c61abd15bb78e28bb48bff6900d3138c74322" && return 0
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
  hash_is "$1" "d6fe8ecb83cb5fafd638ce05abaace86c42cf63d60afdc3582800458a16da4d7" && return 0   # Nextman Lite 2026.12.01.1340 (r42-lite1), left by its Remove
  hash_is "$1" "04d9e3700173bbd92714318134dc955a1f8c949cf2613717d32d415da53ae7aa" || hash_is "$1" "0bacf756d34d7eae98ca2095ebb6be62150fc2747b6611c31a834478ae362967" || hash_is "$1" "171749afa0a1fba5252e15d308c47602110dfe19ccbc15d389204e215e27bdf9" || hash_is "$1" "18a0715d6f52c4b672679fe455fdfb2477891f9b474e04c955bca93d032153b1" || hash_is "$1" "27346894f118ff80aad15d154e6782862642a71856eea4d7989eb0bf6b00a9ce" || hash_is "$1" "2866d06db0208eafa78ee63bd0d057d1a1b7bb1e7f35a2615bc00124e4488328" || hash_is "$1" "3bfb9cd2e1c19d0cc6b9b4be3340b0f97408d80cafd3eaaa550a5f41f5c26920" || hash_is "$1" "3faa9c835e4d4a0ef5122863fa180b4f3e907b2e64f62ca1deb7b1080a0291a4" || hash_is "$1" "44d65f50b296d341bcb1f952aa5df5c5749c1ba2f32f3ea7b971252b1d3d5b25" || hash_is "$1" "46356ff807d28bce13f91b9d632d3dc36b0e968cd8a672f329e9741b2eaf29da" || hash_is "$1" "4e655e4dc5639dc1fcbad0e8f5162f4ea2b022105464c7a67ea05ceb9b275525" || hash_is "$1" "53efcd59b471600d11c9740c3b1cc851232e10cefa663cedb017438388bcbaed" || hash_is "$1" "5fcc8d9e0feffc47cf475ad9140eda7b3618f78a4adec45c91d13de453a13e78" || hash_is "$1" "66fa72c8462a3b811ff47aef07c35e04a9a03d890e0049406c62e33cb7ebfd5f" || hash_is "$1" "6cf14803937b0a6288edb5051206d0055b83d7edbc12a30e27437ea073f96aad" || hash_is "$1" "6d92e5ab8977baab9cc2c1e8662555b070fdf4a00e2895cd28bc72fc230823a0" || hash_is "$1" "7d869a20c43e39c838caf31b231081df26a6483e51e0c1cbb37c0862a7877b26" || hash_is "$1" "8b5ce95fca8800d4883b9d34b8deed75ad48496e41a4af9d9114a6f038c321e3" || hash_is "$1" "9435227e4f1d86c2e7a4f05c82743836e60be7da8031610b0a74f7e9b026e69d" || hash_is "$1" "9d5c669c6a252529cc1fc95033d55228668d2d8b7269e803e8f3aebb885f1a6a" || hash_is "$1" "af584f917ac0c8b8846a42bfda4fb9735b46fb2e88051ae5da2cfaa21a851eb0" || hash_is "$1" "b6749522f599dc6d618a2af38aba5899dccb11eda1a6cbb19d5759c6194364e6" || hash_is "$1" "c1af5405f827f20c63f52673edf89f435f9d3b51d26df56e29d910ce2a6677b7" || hash_is "$1" "c866867bb5cc7108507f74b982320842f5f8d0264ba4c506d30de18b1363360f" || hash_is "$1" "ca619c7c2bdcf04ee767b9854be641d999699e3eaac9155509eef8c848a8b867" || hash_is "$1" "d3d35c411c3e461c2844e9d1f0308fcc34584faa8cf8753bef7ff24ca8e58f85" || hash_is "$1" "d44c39f1667673547b01c9d3f96943e7602c8abaee2acffae28d4452a2a29b04" || hash_is "$1" "e2290c55ed4d1bb844ff40353fda7b1d87b3b1678a9585beba2796ce4660f70a" || hash_is "$1" "e23f768be43f4bb2e8a164184198904bf5cc81d0a7fc05647e4fb116c7abd92a" || hash_is "$1" "ed2dcbb244c44e651f454dded96a62c6cf5f436f7205fa203eea42c2a7a30a31"
}
known_launcher() {
  hash_is "$1" "5c2d32d17b2a382144f99daa13870f6596bdb8d12ad0dda9c46122640dcdff70" && return 0
  hash_is "$1" "1d9f70374abce18d45cba5f3431140a57250c11bcf7a20e2e0498deaabb9dc44" && return 0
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
  hash_is "$1" "f72e6ef86a8f6d8e7e1dd577748d738522ff3afad55e48567658adb55378667e" && return 0   # Nextman Lite 2026.12.01.1340 (r42-lite1), left by its Remove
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
echo "Patchman v1.5.1 full installer (NW-ZX300 port r43)"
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
if [ -e "$ROOT/preload/NfcService.so" ]; then known_nfcemu "$ROOT/preload/NfcService.so" || fail "Unknown existing NfcService preload"; fi
[ ! -f "$TMP/RECOVERY_REQUIRED" ] && [ ! -f "$ARCHIVE_STAGE/work/RECOVERY_REQUIRED" ] || fail "Pending recovery snapshots require review"
[ ! -L "$TMP" ] || fail "Unexpected staging symlink"
"$BB" rm -rf "$TMP" || fail "Clear previous staging directory"
[ ! -L "$ARCHIVE_STAGE" ] || fail "Unexpected archive staging symlink"
"$BB" rm -rf "$ARCHIVE_STAGE" || fail "Clear previous archive staging"
require_space /data 4096
require_space /system 49587
require_space /contents 21366
"$BB" mkdir -p "$ARCHIVE_STAGE" || fail "Archive staging directory"
ARCHIVE_READY=1
UPG="/contents/$(nvpstr ufn).UPG"
fwpchk -f "$UPG" -c -2 "$ARCHIVE_STAGE/bundle.raw" || fail "Extract bundle"
BUNDLE_HASH="$("$BB" head -c 20763938 "$ARCHIVE_STAGE/bundle.raw" | "$BB" sha256sum | "$BB" cut -d' ' -f1)"
[ "$BUNDLE_HASH" = '8bdc189c63b2ccb248163584b7e79aa6dd844517d69804c3f55925442c231a94' ] || fail "Bundle checksum"
STREAM_OK=0
if "$BB" head -c 20763938 "$ARCHIVE_STAGE/bundle.raw" 2>/dev/null | "$BB" tar -xzOf - queue-cache > "$ARCHIVE_STAGE/probe" 2>/dev/null; then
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
"$BB" head -c 20763938 "$ARCHIVE_STAGE/bundle.raw" | "$BB" tar -xzf - -C "$TMP/files" || fail "Unpack bundle"
for member in shim profile ui-helper guard panel queue-cache log-policy goto-navigator goto-logic goto-native goto-status goto-target audio-path audio-path-labels cassette preferences tape reels wrapper boot original-daemon original-boot gate year-shim year-builder year-view year-exec year-js year-status photo-view photo-component player launcher sort-panel topbar-batteryindicator topbar-batterystate topbar-headerlayout topbar-nativebatteryicon topbar-nativeglyph topbar-playbackglyph topbar-rightcluster topbar-speakerglyph continuous-title list-search all-tracks bt-panel bt-button btrx listsearch zhuyin-js zhuyin-keyboard zhuyin-key zhuyin-tones wifid wifi-mod-compat wifi-mod-cfg80211 wifi-mod-wmt wifi-mod-wlan wifi-wpa-supplicant wifi-wpa-cli wifi-iw wifi-dhcp wifi-state wifi-rows wifi-panel topbar-wifiglyph netplayd net-state net-home net-tiles net-row net-nowbar net-nowplaying net-music net-receiver net-img-music net-img-music-pressed net-img-receiver net-img-receiver-pressed qjs yt-solver-lib yt-solver-core net-signin net-rowoptions net-queue sstrack apphook dsee dsee-engine dsee-model dsee-state dsee-row dsee-page dsee-text i18n-tr i18n-patchman wifi-text net-text net-swipe net-swipe-area net-favorites net-meter net-loading net-minibar net-nowifi net-shuffle net-repeat net-powermenu net-img-wifi-large pmlevel wifi-fivemark dsee-bt-effects dsee-bt-state dsee-bt-unavailable llusbdac llusbdac-ko usbdac-page usbdac-text usbdac-direct usbdac-shared screen-settings-sed covers-cache covers-pins settings-fade topbar-dseebadge topbar-dsee-hx topbar-dsee-ultimate topbar-dsee-ultimate-wide net-spectrum net-spectrum-js usbdac-setting-row info-header info-credits info-text info-version info-art keyboards-js keyboards-popup keyboards-choices keyboards-names topbar-batteryhistory keyboards-globe keyboards-globe-pressed info-wordmark pmsplash topbar-activity pmboost usb-awake nfcemu pmnfc nfc-panel nfc-state nfc-text net-img-card net-img-card-pressed net-nfc-page nfc-add nfc-list-row nfc-types nfc-off nfc-img-large nfc-img-felica nfc-img-stat nfc-img-add kernel-tune cassette-tapes cassette-text cassette-row cassette-panel cassette-taperow cassette-tape-ahf cassette-tape-bhf cassette-tape-chf cassette-tape-duad cassette-tape-jhf cassette-tape-metal cassette-tape-metal-master cassette-tape-ucx-s cassette-reels-chf cassette-reels-metal-master list-edges list-edges-js option-marks-js choice-row hold-keys nfc-splash net-lyrics net-downloads-entry net-download-mark goto-icon lyrics-lookup lyrics-sync lyrics-mark lyrics-icon; do
    [ -f "$TMP/files/$member" ] || fail "Extract member: $member"
done
progress 20
"$BB" rm -f "$ARCHIVE_STAGE/bundle.raw" || fail "Release archive"
hash_is "$TMP/files/sort-panel" "1eddb6530986555872388b21758e3aa4fa4f1949bbd96fc93e9a11d6ecc288b4" || fail "Payload checksum: sort-panel"
hash_is "$TMP/files/topbar-batteryindicator" "f26c3818bf77acf986237506af61cb12bf88ba664436e09092d267afee76045b" || fail "Payload checksum: topbar-batteryindicator"
hash_is "$TMP/files/topbar-batterystate" "ce5321d020488306d9851e3fe676a20d0205e822237fc8c164534c55f13ec1c2" || fail "Payload checksum: topbar-batterystate"
hash_is "$TMP/files/topbar-headerlayout" "a2dfdd2bd754335c66ba2b0cd49040b46b2fd9734809b6a6ae50d220cfa6c8af" || fail "Payload checksum: topbar-headerlayout"
hash_is "$TMP/files/topbar-nativebatteryicon" "9c8e6a71c9532c2be705340ab69c87507f677bbbc19849fe9c5e636e1932eaf6" || fail "Payload checksum: topbar-nativebatteryicon"
hash_is "$TMP/files/topbar-nativeglyph" "6c5d1ce281c85d0f3ea79e86fc693f614a05b3981df7883ecf1801f064bf20d0" || fail "Payload checksum: topbar-nativeglyph"
hash_is "$TMP/files/topbar-playbackglyph" "0e9b4475931c6c84ad1bee903038965ebe7fc450086323729933307a4780f595" || fail "Payload checksum: topbar-playbackglyph"
hash_is "$TMP/files/topbar-rightcluster" "15ed0c5af54d74b643a8b3f3242133553c7cc599bc47cd5306017b2b9cf6cd0b" || fail "Payload checksum: topbar-rightcluster"
hash_is "$TMP/files/topbar-speakerglyph" "3714c03b67c2d808b35596b0bc54b4384a70ceae8da6481dacf1737d91af695c" || fail "Payload checksum: topbar-speakerglyph"
hash_is "$TMP/files/list-search" "a7685b3dd65b63b19283756b36cd15395aedf91218fa8007ffc8e206fa1bebc6" || fail "Payload checksum: list-search"
hash_is "$TMP/files/all-tracks" "2c1482c24e2dd4ca50ada6e7cd5f21300288f71a84f7bfb9e1fbb8aca0d6b768" || fail "Payload checksum: all-tracks"
hash_is "$TMP/files/bt-panel" "a28d133e33d86c1cae5818f87632efe08ce4dc0280e82a5db7032f62853f058c" || fail "Payload checksum: bt-panel"
hash_is "$TMP/files/bt-button" "50862c2cf02b858a2728999bc51ec72fdc2bdf83a5fcc9d2f7f35caecc6bcf66" || fail "Payload checksum: bt-button"
hash_is "$TMP/files/btrx" "96db5b13be2b9799cd5b543ae867334b0a2f10087c84b35939e1e9a9d67ba22d" || fail "Payload checksum: btrx"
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
hash_is "$TMP/files/wifid" "21faa2acca34ac2967749c2624bc97e61af9aa0e86c407ea227179e6043a93f1" || fail "Payload checksum: wifid"
hash_is "$TMP/files/wifi-mod-compat" "760bc06fedf4ee96e733ac15b3726ff7584b97a16c57c5987c6832cfb489925a" || fail "Payload checksum: wifi-mod-compat"
hash_is "$TMP/files/wifi-mod-cfg80211" "59d2aabcc03df154d62ca010f41c729b2ff171486f716c3b13f9bf1bc38ff221" || fail "Payload checksum: wifi-mod-cfg80211"
hash_is "$TMP/files/wifi-mod-wmt" "924c5432bb5dfe583e74168117a08aab62e35f2c9e398d1397dedc374993f253" || fail "Payload checksum: wifi-mod-wmt"
hash_is "$TMP/files/wifi-mod-wlan" "105daedc705a14dbdf565fc036699d9076d5ef1eebca6f0532f95af3fa90087e" || fail "Payload checksum: wifi-mod-wlan"
hash_is "$TMP/files/wifi-wpa-supplicant" "9bf31931872881c8b812888d0ff527853deeb3a2d360b6a98f6701d9c6294a29" || fail "Payload checksum: wifi-wpa-supplicant"
hash_is "$TMP/files/wifi-wpa-cli" "4be474fd1ec92f0029369be5afb24b922df2bde6eadc66e0342b4fa5b381fb19" || fail "Payload checksum: wifi-wpa-cli"
hash_is "$TMP/files/wifi-iw" "2fea7a56d95e44c890162772764f31122475328f1720caffc4df15bb08848e25" || fail "Payload checksum: wifi-iw"
hash_is "$TMP/files/wifi-dhcp" "9b91a3bc30062c42f46d25d8d12940bf084330bc53e641b44221f84759750742" || fail "Payload checksum: wifi-dhcp"
hash_is "$TMP/files/wifi-state" "b960686810414f9749cf14c9eeed9eccbea5611cdac4c245d69f8302392108a9" || fail "Payload checksum: wifi-state"
hash_is "$TMP/files/wifi-rows" "0f1e9c38a330b84aafa3cfce12bf4cbeca1f1e00cbe2b24df7ee4141d0628fbc" || fail "Payload checksum: wifi-rows"
hash_is "$TMP/files/wifi-panel" "ebf8bff58a7ceb7ae2c166b8be12b07fbad5d6b60991d52c4bd00e3cf6de2a8d" || fail "Payload checksum: wifi-panel"
hash_is "$TMP/files/topbar-wifiglyph" "50fd3724932c3b7de4ed344f86445790e87512c5ce040aab2ed63b189a5a7240" || fail "Payload checksum: topbar-wifiglyph"
hash_is "$TMP/files/netplayd" "5ddfce147053dee1f9ce309b30dc507b92af7939d9714fb01569ee2c1726e6dc" || fail "Payload checksum: netplayd"
hash_is "$TMP/files/net-state" "75f8be7cafbea1d7800ab3a6124a5c716c5aadd28d8bd787f94418073aba18b0" || fail "Payload checksum: net-state"
hash_is "$TMP/files/net-home" "ffe57a54ec44bcf7277ba2fdf65cc5dcdf2c7430fa82d23b986bbb6cd97e7685" || fail "Payload checksum: net-home"
hash_is "$TMP/files/net-tiles" "df64a78cc2ed0497185c2b80f2605095c4c4ac4febdd3fc244b625a0b2dd3bc4" || fail "Payload checksum: net-tiles"
hash_is "$TMP/files/net-row" "ffb96d022c3e8aa70675ec1a22948cb1aaf722911fde1020fa37f58a520df346" || fail "Payload checksum: net-row"
hash_is "$TMP/files/net-nowbar" "52b44cb6c502dd27e1a6b310db0729af116d9cede4427723ca23db1d5f40382e" || fail "Payload checksum: net-nowbar"
hash_is "$TMP/files/net-nowplaying" "3a2b496121ee8605ef356f2de1edfa1b09d4bad61fd4f7c26033e5a51401e55a" || fail "Payload checksum: net-nowplaying"
hash_is "$TMP/files/net-music" "0ea2a900faf78e56fd60e98506943f45cef124b6d2a9317c0d25b9f52244387d" || fail "Payload checksum: net-music"
hash_is "$TMP/files/net-receiver" "5d132a9962c22eb2ebb220e9f45a7bc59257e2f2a8d9116e821936b301ad9e52" || fail "Payload checksum: net-receiver"
hash_is "$TMP/files/net-img-music" "a2cec99b76cb02cf6e06d0253ca14f38329b0dda50a7ee9815dcbabcf32305ea" || fail "Payload checksum: net-img-music"
hash_is "$TMP/files/net-img-music-pressed" "5aec55ae61f86fe13d534615543da8a610c423492dce0fcebf33550e2ffb9fef" || fail "Payload checksum: net-img-music-pressed"
hash_is "$TMP/files/net-img-receiver" "bccfc4c11f0c18e8efd602a40ece8145412d6f219e061dba7ddb07e275b5a57f" || fail "Payload checksum: net-img-receiver"
hash_is "$TMP/files/net-img-receiver-pressed" "ec6cecf751911156fa7510542d826a763a3956b916b119ac91c355421150918b" || fail "Payload checksum: net-img-receiver-pressed"
hash_is "$TMP/files/qjs" "ea09bd79e5d677ddd8e82f8cd90672ff2b926c499b1735d3bc44001695f4af41" || fail "Payload checksum: qjs"
hash_is "$TMP/files/yt-solver-lib" "c55987fe697e5b9ee18830163f7af85327e9bb5c3e674b969d38c8d205eaa577" || fail "Payload checksum: yt-solver-lib"
hash_is "$TMP/files/yt-solver-core" "18da6ce0758b416e7ae645084f4f8801f9f9d59d6c477c05eaa0ff94ebd8cc00" || fail "Payload checksum: yt-solver-core"
hash_is "$TMP/files/net-signin" "2042ff19e75a4abf503f2b5ece3318625ae954d34103d25bad12eac1a66cdb01" || fail "Payload checksum: net-signin"
hash_is "$TMP/files/net-rowoptions" "e41f3e799349553c7c8d27e8de70565c22e64cc22cec2a02750e524f16abf965" || fail "Payload checksum: net-rowoptions"
hash_is "$TMP/files/net-queue" "ea9a6d5b78602d828f96391e86861f11b74a74da4d4dfc1d3b6d6f2b8706d3f9" || fail "Payload checksum: net-queue"
hash_is "$TMP/files/sstrack" "c47c9b446a25561ca1965041f16e2d999867056de61166d717374201efee448d" || fail "Payload checksum: sstrack"
hash_is "$TMP/files/apphook" "5512d68b3b251fcdab6e5843e5a8f3db53f022c441e181318f389dea454a931c" || fail "Payload checksum: apphook"
hash_is "$TMP/files/dsee" "0ea608618c1688e97acac89654aec0758fd5d9162646d0ac7e51cd101a8503c1" || fail "Payload checksum: dsee"
hash_is "$TMP/files/usb-awake" "09bd3a92caf2a22f8ad837f7aa4c8c2c1e9ea948baf7e664d93c4f010c1f9a1e" || fail "Payload checksum: usb-awake"
hash_is "$TMP/files/dsee-engine" "dfd3481e5be322f306acef4fac08ce85b204821570597e72c541a1978ce305b8" || fail "Payload checksum: dsee-engine"
hash_is "$TMP/files/dsee-model" "dfc87d4b071c8b6a295690daefc2df889e827c393ae0411d54bcd14d5d3956f4" || fail "Payload checksum: dsee-model"
hash_is "$TMP/files/dsee-state" "5117ab747688dacc7f7a9dd16c162bddde5ebb747c022bdfe73c84ef66a6ff13" || fail "Payload checksum: dsee-state"
hash_is "$TMP/files/dsee-row" "ea84b6c632de68b9c59c0b523138c094c09b4469fba9d09f8f50f99448b57ff8" || fail "Payload checksum: dsee-row"
hash_is "$TMP/files/dsee-page" "de7cf6b079448c868d80034835db73e489b6853197c27e5dfbc33f287b4b50f5" || fail "Payload checksum: dsee-page"
hash_is "$TMP/files/dsee-text" "de525116a3c33b6ed06e638fc4ef3469cde58ad9db690ef6c421b2d859f7fb8d" || fail "Payload checksum: dsee-text"
hash_is "$TMP/files/i18n-tr" "1eec0eca1ecc5b36285f201adc23f3a7a4e3ce85da0dd5a5cf0e5539392a3c00" || fail "Payload checksum: i18n-tr"
hash_is "$TMP/files/i18n-patchman" "84dc497d5a1fd7d13d9609fc7d7b795bcdd76b4efb9ab149bf5fd504ed24217b" || fail "Payload checksum: i18n-patchman"
hash_is "$TMP/files/wifi-text" "4a05626f9b49ef34eef977ca0a53335650143bcfe11384b379d1e0a905bc7896" || fail "Payload checksum: wifi-text"
hash_is "$TMP/files/net-text" "10ccba5c099eb25afee837ab5ba09fc816eabfb6d219b1de7f912e560920578f" || fail "Payload checksum: net-text"
hash_is "$TMP/files/net-swipe" "b8ada9650174ae9e8811922274eb8712fd28f2cf91e8dc1aa1483d688b8dc3c7" || fail "Payload checksum: net-swipe"
hash_is "$TMP/files/net-swipe-area" "f90e0dc1204251e0ba05d1cae9afeb21957f70c35090314400d3f8b7f850f5c0" || fail "Payload checksum: net-swipe-area"
hash_is "$TMP/files/net-favorites" "1c4f826b9d6a492abbd549ee15723df1e3528f8ba0ca28e8d72f8a4bce480f88" || fail "Payload checksum: net-favorites"
hash_is "$TMP/files/net-meter" "dbb80442d3798a2fbd0d4a29a57161db5ba3569fd096825afe70621d1f243fb5" || fail "Payload checksum: net-meter"
hash_is "$TMP/files/net-loading" "15374a5479b0c2d27a2ed5fb51b5ba2805b716e578a91c5341b2d721f9c25c73" || fail "Payload checksum: net-loading"
hash_is "$TMP/files/net-minibar" "87239894a2355e6e7b0adf58d4a971f2ec2e0224374098881d267dca905ec21c" || fail "Payload checksum: net-minibar"
hash_is "$TMP/files/net-nowifi" "ecef46971cf4253389ee66d98f8a0db3336041b33c99bb5792ab242fc89d428c" || fail "Payload checksum: net-nowifi"
hash_is "$TMP/files/net-shuffle" "0a358965b13b1e9dda17e3a4beee5e0bb57334e02c856127471975f0b296e425" || fail "Payload checksum: net-shuffle"
hash_is "$TMP/files/net-repeat" "cdf7779be36468728c0a6fdfce2c5703113de0724c02284f7ad91f94633c5a6a" || fail "Payload checksum: net-repeat"
hash_is "$TMP/files/net-powermenu" "30f90e9dc83e29c95d6db0132948d20f5fbb6f33dc124a586892d20c9b3945c8" || fail "Payload checksum: net-powermenu"
hash_is "$TMP/files/net-spectrum" "e963b3385233b456fbd5c9f9ec153181892687b5c5b5abaa5854142690f833ba" || fail "Payload checksum: net-spectrum"
hash_is "$TMP/files/net-spectrum-js" "419634cce0c7b513c1f71ad61febdfa0861dd0ae0407f74d49620f1abba4d57e" || fail "Payload checksum: net-spectrum-js"
hash_is "$TMP/files/net-img-wifi-large" "493c1eb6970f8553a1113ff60737fb75e6799e63059c040350c9937128ff62e7" || fail "Payload checksum: net-img-wifi-large"
hash_is "$TMP/files/pmlevel" "35a1cacc4489a0116d9537a5abe2d6b0756f5c77786612afc009a425c67eba2c" || fail "Payload checksum: pmlevel"
hash_is "$TMP/files/wifi-fivemark" "f7a76a7ab0328cb89cb3e466a33470519429bca41545d3aba6a0cba7d1d5772b" || fail "Payload checksum: wifi-fivemark"
hash_is "$TMP/files/dsee-bt-effects" "e5fde588248f5aae07bd58e1c2abd14c289f91fc6f55f39f47a95f9d30aafd18" || fail "Payload checksum: dsee-bt-effects"
hash_is "$TMP/files/dsee-bt-state" "f209a2aed79a0e2f04a4f90b4de4ef1b76e90118cd2bc7ba0bc7ac9215d58d46" || fail "Payload checksum: dsee-bt-state"
hash_is "$TMP/files/dsee-bt-unavailable" "0224b065d71f3dab270a06691746f3649eb69ca9ec95086668bbf31eb258275a" || fail "Payload checksum: dsee-bt-unavailable"
hash_is "$TMP/files/llusbdac" "ba404d19139ceadb2e84b5dfaa612c372fd6c0f7ae8c6ce20d077d08b221560d" || fail "Payload checksum: llusbdac"
hash_is "$TMP/files/llusbdac-ko" "38f3eca75cccefc8422a2e05fb244ba6d4b1ddb56b4f5f28fda1eeacf4773cbc" || fail "Payload checksum: llusbdac-ko"
hash_is "$TMP/files/usbdac-page" "9b4b1210590e4ef5813684b6de3cab20736b2f55c3c1737507114368b46746ce" || fail "Payload checksum: usbdac-page"
hash_is "$TMP/files/usbdac-text" "e3fc2ca6b10ad9449cc68bdf26919bb8fdb6b81b0ff73309ae11162c488517a7" || fail "Payload checksum: usbdac-text"
hash_is "$TMP/files/usbdac-direct" "d144c07013217ba9e3e0f2d598cced0a83dc712b6f666810ae7a3aaa672a8eb7" || fail "Payload checksum: usbdac-direct"
hash_is "$TMP/files/usbdac-shared" "fcd1d201aba8e443985d935d8da12d683769347fc278dd1c013d3c93248dee0e" || fail "Payload checksum: usbdac-shared"
hash_is "$TMP/files/usbdac-setting-row" "bc0b685207d1e56ebdfeca8f20bf6fb8b4df7eed84c0a97000b00ff97a0f22f0" || fail "Payload checksum: usbdac-setting-row"
hash_is "$TMP/files/screen-settings-sed" "7175ce51b1d6941f9dc896899d34f3ff7e841a12803b35e30bf0fd049c8b09a1" || fail "Payload checksum: screen-settings-sed"
hash_is "$TMP/files/covers-cache" "7672edc85c1a15d8576d2dd8173a3d84fd9a8c5c8442c474c05ce349eec9f203" || fail "Payload checksum: covers-cache"
hash_is "$TMP/files/covers-pins" "7c662820a76fe80d3443d80becf46792690b49f5b7b49d2a42c869e7b1970f7c" || fail "Payload checksum: covers-pins"
hash_is "$TMP/files/settings-fade" "54e857bebc649cac2e30d5b0a102aa664d0b535d52964268c8b97c90f755e478" || fail "Payload checksum: settings-fade"
hash_is "$TMP/files/info-header" "c3ed4cc70bc2863cde37d8b61be68ac17a76724b0014b08b3397fdc84024be2d" || fail "Payload checksum: info-header"
hash_is "$TMP/files/info-credits" "b1ca47a4d84feafbb38f71ae289a0266b8f07cc865c7255e82bccc3ee09becfe" || fail "Payload checksum: info-credits"
hash_is "$TMP/files/info-text" "1e94d9dd3997f7e074c4985fe6798dc331b0e5691152acd4d6e6a8806cda9e6b" || fail "Payload checksum: info-text"
hash_is "$TMP/files/info-version" "5cacaefb3669e0b7f9e21dfd0925f643684d35443b86a2c89dd7a9f77d27f744" || fail "Payload checksum: info-version"
hash_is "$TMP/files/info-art" "dfe950b8654f4f2ba66e85e364c2c41a7ce028a6689cc23a4922bc4a87cb8f7c" || fail "Payload checksum: info-art"
hash_is "$TMP/files/info-wordmark" "5bf02a6654e65c595d109711b15fc8a317275f7af467d1933c8e888380292a03" || fail "Payload checksum: info-wordmark"
hash_is "$TMP/files/topbar-dseebadge" "bd4b12ca28879398a3cbdd7a191c2b037b3c8c626d1f12fbe508df36cc3cf068" || fail "Payload checksum: topbar-dseebadge"
hash_is "$TMP/files/topbar-dsee-hx" "ef5960827e938f499678f334556b8f0a20212a435932fb70524f2d8a054e1a4c" || fail "Payload checksum: topbar-dsee-hx"
hash_is "$TMP/files/topbar-dsee-ultimate" "8135a81f74ea57a77b66b5797ec3223c5e2e4e1d7a8b96c5f36707c14fcd0501" || fail "Payload checksum: topbar-dsee-ultimate"
hash_is "$TMP/files/topbar-dsee-ultimate-wide" "21bb577b1e1bc20f23a34ecb19f295046d5f026b96ae82f2fafb92a88cc54a2e" || fail "Payload checksum: topbar-dsee-ultimate-wide"
hash_is "$TMP/files/topbar-batteryhistory" "f456749e77b8a4bf6b41b76c18dd091213562fa5ff6d5880c516f9a49ceed5bd" || fail "Payload checksum: topbar-batteryhistory"
hash_is "$TMP/files/pmsplash" "9749e92e8c37226b6c050b8aa1c1d325cf1fe2266e6d28eb7ec5b8cd1433a951" || fail "Payload checksum: pmsplash"
hash_is "$TMP/files/topbar-activity" "909166b97c16ac1aaec9a76f0b9123682004bec531cb20aaae3ca8fde5a4818b" || fail "Payload checksum: topbar-activity"
hash_is "$TMP/files/pmboost" "4a72b1a9e7a06f460e0db8081e6ff602b95eed004f48fe2610dfd385f141fdc9" || fail "Payload checksum: pmboost"
hash_is "$TMP/files/kernel-tune" "054b14d2b4b2dd2c8c8351c63163bbaa7a3a2aefa469e0485bb99020a6cb73ae" || fail "Payload checksum: kernel-tune"
hash_is "$TMP/files/nfcemu" "45b2b3952a5839a5646ed6d0d513684bbd0875b6257abe46c9621240608e9846" || fail "Payload checksum: nfcemu"
hash_is "$TMP/files/pmnfc" "298bfdab02adec61246553b87c67d5ef6ae28b4f57423ff5ce7b2af372939744" || fail "Payload checksum: pmnfc"
hash_is "$TMP/files/nfc-panel" "c784117a0bd0adff28a8e0d31fbcb50915992850b2bcfb2ba1e10188cdbecf8f" || fail "Payload checksum: nfc-panel"
hash_is "$TMP/files/nfc-state" "1a783c9879cff52bfe99a0702c8c14b8791fb50646561ce13434aacea790dbe3" || fail "Payload checksum: nfc-state"
hash_is "$TMP/files/nfc-text" "5a4a5c70975e8d99e7cbd79e8205d518f54b5273fa2b6c21035bc80476c94f38" || fail "Payload checksum: nfc-text"
hash_is "$TMP/files/net-img-card" "c3bb33627f8f3223d871ea4803191a2904079c0937e07949dd86c9b2a4009f81" || fail "Payload checksum: net-img-card"
hash_is "$TMP/files/net-img-card-pressed" "504cf12c4778718e76f40fc4f5a828c03218cc07a136dbbb0f613e623052c0e4" || fail "Payload checksum: net-img-card-pressed"
hash_is "$TMP/files/net-nfc-page" "dd55d783d404ea012ffb04c7a40a52f88ebdf3ee9cf0a74a2a8b9b1e3514632f" || fail "Payload checksum: net-nfc-page"
hash_is "$TMP/files/nfc-add" "484f1291da07944d0038ee752ec727c25ea457ace95b1451a0b4ca44fe0f4b01" || fail "Payload checksum: nfc-add"
hash_is "$TMP/files/nfc-list-row" "9d9aa21ad1004d666c4cd44f7a3507b4599652626c690fbb075612975fe0df9a" || fail "Payload checksum: nfc-list-row"
hash_is "$TMP/files/nfc-types" "e5a43e94caa4e2e6f0837031c1a327477f9e921b95d98007d7ddd27cfdd2c306" || fail "Payload checksum: nfc-types"
hash_is "$TMP/files/nfc-img-felica" "9e6e07d0c36a4d1525c049cabaa0fac9ec8e08b9f38ed66a96d66883a4ab576b" || fail "Payload checksum: nfc-img-felica"
hash_is "$TMP/files/nfc-img-stat" "5d70c64280003055c6cfdbacffa34e6d8e72e9eabcd8a0bf6ac466b23784cc4a" || fail "Payload checksum: nfc-img-stat"
hash_is "$TMP/files/nfc-img-add" "0c25e8ff64f106ba8eae72f4b8aae5d9ce2ba309e9e620e5bed60b64d7cdb906" || fail "Payload checksum: nfc-img-add"
hash_is "$TMP/files/nfc-off" "3dae7064a35d001da5acc80688f0bd9168a330f200ac1e6c49b14fbec91b3edb" || fail "Payload checksum: nfc-off"
hash_is "$TMP/files/nfc-img-large" "2ccb1263c3b3b4642fb00c72b1b00101f7663e5122866de80f1f8dbab3bae3ce" || fail "Payload checksum: nfc-img-large"
hash_is "$TMP/files/shim" "587e7b085fca1e4f6ab5e99e76bf29cde5a6c3e13029b9d1b4097ee87a93aaec" || fail "Payload checksum: shim"
hash_is "$TMP/files/profile" "6c8b23b3cd649856f2b8bb778e8ad69cb5291d406079c4f754ab0b62eb15d79e" || fail "Payload checksum: profile"
hash_is "$TMP/files/ui-helper" "e42373ba09d8e93003518ea356c84392900ef4ca58352b381e2d1d5d9d067284" || fail "Payload checksum: ui-helper"
hash_is "$TMP/files/guard" "e44e1bc2b07751c055115cb45b51fc7826556b7e5a35318c3ad91cafc3b579c5" || fail "Payload checksum: guard"
hash_is "$TMP/files/panel" "46cb0c9b2bc94fde555df4c0f5a5cd1b265b75c2dfe181315022686ac4c589f5" || fail "Payload checksum: panel"
hash_is "$TMP/files/queue-cache" "651027e7d13f1d5752a21c9077633b406ff1fc250a5efa6fbb616996f3f82ea3" || fail "Payload checksum: queue-cache"
hash_is "$TMP/files/log-policy" "da3b09419a6acce3e513ffa6e3591f7f9aff92adf7b285f1ad1e54e8a56649d7" || fail "Payload checksum: log-policy"
hash_is "$TMP/files/goto-navigator" "6a00eb657b65bef78302d33f4eb62be31ccf29be60a965d5c843889f1849b147" || fail "Payload checksum: goto-navigator"
hash_is "$TMP/files/goto-logic" "154ef0af9f800570e840e5c94e918d719b37b703d959a6ba8b321d65596cdfde" || fail "Payload checksum: goto-logic"
hash_is "$TMP/files/goto-native" "a1a79f681cbf12d4f416db4a2df2b782ab95a3d43dfc43ff775f0b9ee177de3f" || fail "Payload checksum: goto-native"
hash_is "$TMP/files/goto-status" "367fdf9d213b882cebc499fdd7a7a1b9deb5ae78b6873127d9a3db9b228592f6" || fail "Payload checksum: goto-status"
hash_is "$TMP/files/goto-target" "ba3e334a06ad58c2dff9c930e8835791c47902d1a9d5466d09603b706328a45d" || fail "Payload checksum: goto-target"
hash_is "$TMP/files/audio-path" "209a35f8d30a4a6e8843db67621de23bab650eaac48c9e7fe97ea3e6e999eb46" || fail "Payload checksum: audio-path"
hash_is "$TMP/files/audio-path-labels" "a929a8dc9881363090103141176ab2a7a44cd385ca6eb511246426f3ce4fccea" || fail "Payload checksum: audio-path-labels"
hash_is "$TMP/files/cassette" "c0a1b002ac9d4e2f32f50443cee6089d630dd73d57e3c726ed6c86b905fa3437" || fail "Payload checksum: cassette"
hash_is "$TMP/files/preferences" "5d4da9140d98a63f71cad718b2bfe5ae429ce10b4fd2e0b56d077cd952432fcc" || fail "Payload checksum: preferences"
hash_is "$TMP/files/tape" "24b832295153a5891d9fe5ea8358de3d43844330457a81e9068b19aad35bfb36" || fail "Payload checksum: tape"
hash_is "$TMP/files/reels" "3b1091e96145b7f78d8a5b73acadc03931ebdef19fc28d3d6b4c5c1baebbfda4" || fail "Payload checksum: reels"
hash_is "$TMP/files/cassette-tapes" "a788f217c5eec83c9b233be7bd30be8d5e8c68f6918b64f7dfb4054105e76d84" || fail "Payload checksum: cassette-tapes"
hash_is "$TMP/files/cassette-text" "6ac2089baa8e95db24d14ffac04b01beddc24b5dcdcb3831b794dda1a34d10d2" || fail "Payload checksum: cassette-text"
hash_is "$TMP/files/cassette-row" "280d52d28649d1e8d3de67e44bfafce19e038e8d01470b620d783c07e8866d14" || fail "Payload checksum: cassette-row"
hash_is "$TMP/files/cassette-panel" "5e84d95eacd83ae18e5ad0276a566bc8f4297c089461d58fac3b656517658a60" || fail "Payload checksum: cassette-panel"
hash_is "$TMP/files/cassette-taperow" "95c8e3c7cb9444552136042f20ede59972a66373fbe839f315d5d21730aaa8d3" || fail "Payload checksum: cassette-taperow"
hash_is "$TMP/files/cassette-tape-ahf" "17c5fa615b756f6ff0c50acf6abb0413a6ed7e6d3d2cc36f25edb3bc9b7a7b3c" || fail "Payload checksum: cassette-tape-ahf"
hash_is "$TMP/files/cassette-tape-bhf" "9e66b3bbbb8af950536649bc26d2e9ffd726e049b809001fff2e8a8e8c3c918c" || fail "Payload checksum: cassette-tape-bhf"
hash_is "$TMP/files/cassette-tape-chf" "97260be2397a11cd4700e9554134b7d0efcaab7e67e5b5a297b0baaca37cc656" || fail "Payload checksum: cassette-tape-chf"
hash_is "$TMP/files/cassette-tape-duad" "f26416f7c43b6933f006207b655c5a12200d9b7c051984bf8bcddcc68ca10108" || fail "Payload checksum: cassette-tape-duad"
hash_is "$TMP/files/cassette-tape-jhf" "a0f28bc3c91f0ad04752a36e0b7ae8c8b5649d8179dadaa5e95b77d51236d961" || fail "Payload checksum: cassette-tape-jhf"
hash_is "$TMP/files/cassette-tape-metal" "9c6f529cbdb41beee7e540e1a12d9b340745019f32c5c47278cdb66872d1719e" || fail "Payload checksum: cassette-tape-metal"
hash_is "$TMP/files/cassette-tape-metal-master" "98cc7a64b798dd41c4585e99088eae07c885ee2262d2c475877caea3fa80f014" || fail "Payload checksum: cassette-tape-metal-master"
hash_is "$TMP/files/cassette-tape-ucx-s" "51fbba147ee1de937eb42336dcf74f03b3c2b5122921a72505ee97181ba63c44" || fail "Payload checksum: cassette-tape-ucx-s"
hash_is "$TMP/files/cassette-reels-chf" "841c05c14d1a6accb7d886097f17418e7e82fdcd1b4fddfe5d5fa276d62e241f" || fail "Payload checksum: cassette-reels-chf"
hash_is "$TMP/files/cassette-reels-metal-master" "e6d7ef0f06e478b760b5c2014daf81bb2241a1fda48221227676b65278e2d6c8" || fail "Payload checksum: cassette-reels-metal-master"
hash_is "$TMP/files/list-edges" "a2a4ba63f15e9fddbff9cb8c8a448965da378a6b3564577ed0e15aa76ede4386" || fail "Payload checksum: list-edges"
hash_is "$TMP/files/list-edges-js" "ead07216bb12dadeb16c929587b199660dd780a78f2292e66d64465066ac0adf" || fail "Payload checksum: list-edges-js"
hash_is "$TMP/files/option-marks-js" "5b7bf4a9ee77379cb89677f9155db2fdb7d87c17777f727577bf09f2174b94fb" || fail "Payload checksum: option-marks-js"
hash_is "$TMP/files/choice-row" "2cc548d68e57e258b19e407728ac331f86f0434590f49f9078d3d1394201fe47" || fail "Payload checksum: choice-row"
hash_is "$TMP/files/goto-icon" "502fde6a3dedb35dedad9f980967064a4e716dff4003bf95745c52f171abc49e" || fail "Payload checksum: goto-icon"
hash_is "$TMP/files/hold-keys" "60f7420a157655a0a9f65dffdd22019e506145e814c633411b43244bec46aeca" || fail "Payload checksum: hold-keys"
hash_is "$TMP/files/nfc-splash" "e036a2e1fbd09304ecc9d86d88616db3be7ffd282cf87801f24996a73b3df090" || fail "Payload checksum: nfc-splash"
hash_is "$TMP/files/net-lyrics" "1f64ec967dd8d16bc895d5d459b87f45fb24164da088517d6e3207cd1c9c4882" || fail "Payload checksum: net-lyrics"
hash_is "$TMP/files/lyrics-lookup" "9260bcf04cc0c90603c91110db4bb3f5c1108fede1381cd730c53a3b9c30644f" || fail "Payload checksum: lyrics-lookup"
hash_is "$TMP/files/lyrics-sync" "d4918a9a5e3ca5e018527ed4b7516fdc2926d455a3df825d6fcf47402ac93cc4" || fail "Payload checksum: lyrics-sync"
hash_is "$TMP/files/lyrics-mark" "7c6da6d2c79704d7dbd91c2bd2b9b43730027cfa9f84b5c9315b1399c000dfd4" || fail "Payload checksum: lyrics-mark"
hash_is "$TMP/files/lyrics-icon" "a9977f37a3487dc52c648cf9fef57a48a8de88c6f176ad899851510180590b1f" || fail "Payload checksum: lyrics-icon"
hash_is "$TMP/files/net-downloads-entry" "2f05521c21bc2feea71c58c081f72ff7ae6cdfc16ac13d539ad4822f3b30a234" || fail "Payload checksum: net-downloads-entry"
hash_is "$TMP/files/net-download-mark" "6b4eb44a0ae566ed12d71c5a4fc6d507755d09d66825f3916143e2ec9d04de00" || fail "Payload checksum: net-download-mark"
hash_is "$TMP/files/wrapper" "b4d7fa12b72be559f628b077fc8286d6377f177d268f01965649c21070a91dce" || fail "Payload checksum: wrapper"
hash_is "$TMP/files/boot" "80a34a619b77165ba66018cc845c7f0ba24b21774caab303c2264c2b4bf9323c" || fail "Payload checksum: boot"
hash_is "$TMP/files/original-daemon" "fe4adf07775dc447c18a22a63fb0b59168cce9159bfc509d122ae3d991248a85" || fail "Payload checksum: original-daemon"
hash_is "$TMP/files/original-boot" "7675f7d234b0abadf2909f2e9a274d51fe1d02620d776c4ac6d2ce865ecac358" || fail "Payload checksum: original-boot"
hash_is "$TMP/files/gate" "376310df505b7c2089d915607da45fabd871dea10972915bbc9d3d50846a40cd" || fail "Payload checksum: gate"
hash_is "$TMP/files/continuous-title" "f9fa5582fbdc7ca0a0069f356b714a68b667571e861f6496f5ba15898e1de64f" || fail "Payload checksum: continuous-title"
hash_is "$TMP/files/player" "40bac9719a777e033053839a0ba3c90b0b23f8521408027c1f88b93d6f1ed929" || fail "Payload checksum: player"
hash_is "$TMP/files/launcher" "5c2d32d17b2a382144f99daa13870f6596bdb8d12ad0dda9c46122640dcdff70" || fail "Payload checksum: launcher"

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
"$BB" mkdir -p "$PM/backup" "$PM/dsee" "$ROOT/backup" "$ROOT/preload" "$ROOT/ui" "$ROOT/ui/dsee" "$ROOT/ui/i18n" /system/vendor/sony-cassette/assets "$STATE/runtime" "$STATE/state" /data/sony-album-test/run /contents/PEQ || fail "Installation directories"
"$BB" chmod 755 "$PM" "$PM/backup" "$PM/dsee" "$ROOT" "$ROOT/backup" "$ROOT/preload" "$ROOT/ui" "$ROOT/ui/dsee" "$ROOT/ui/i18n" /system/vendor/sony-cassette "$STATE" /data/sony-album-test || fail "Directory permissions"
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
# r42: Sony's processing mark beside the Wi-Fi mark (the library, the network player's downloads).
put "$TMP/files/topbar-activity" "$ROOT/ui/topbar/ActivityMark.qml" 644 || fail "Stage topbar-activity"
put "$TMP/files/topbar-headerlayout" "$ROOT/ui/topbar/HeaderLayout.js" 644 || fail "Stage topbar-headerlayout"
put "$TMP/files/topbar-nativebatteryicon" "$ROOT/ui/topbar/NativeBatteryIcon.qml" 644 || fail "Stage topbar-nativebatteryicon"
put "$TMP/files/topbar-nativeglyph" "$ROOT/ui/topbar/NativeGlyph.qml" 644 || fail "Stage topbar-nativeglyph"
put "$TMP/files/topbar-playbackglyph" "$ROOT/ui/topbar/PlaybackGlyph.qml" 644 || fail "Stage topbar-playbackglyph"
put "$TMP/files/topbar-rightcluster" "$ROOT/ui/topbar/RightCluster.qml" 644 || fail "Stage topbar-rightcluster"
put "$TMP/files/topbar-speakerglyph" "$ROOT/ui/topbar/SpeakerGlyph.qml" 644 || fail "Stage topbar-speakerglyph"
# r41: the DSEE HX / DSEE Ultimate logo beside the output badge while DSEE processes the track.
put "$TMP/files/topbar-dseebadge" "$ROOT/ui/topbar/DseeBadge.qml" 644 || fail "Stage topbar-dseebadge"
put "$TMP/files/topbar-dsee-hx" "$ROOT/ui/topbar/dsee-hx.png" 644 || fail "Stage topbar-dsee-hx"
put "$TMP/files/topbar-dsee-ultimate" "$ROOT/ui/topbar/dsee-ultimate.png" 644 || fail "Stage topbar-dsee-ultimate"
put "$TMP/files/topbar-dsee-ultimate-wide" "$ROOT/ui/topbar/dsee-ultimate-wide.png" 644 || fail "Stage topbar-dsee-ultimate-wide"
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
# r45 (owner's request): Wampy's other tapes and reels (tools/cassette-art.py), beside v1.5.1's UCX
# tape and standard reels, and the Cassette Screen page in Settings (ui/cassette): the switch and
# the tape for each format. Cassette.qml and CassettePreferences.qml above are the port's (r45).
put "$TMP/files/cassette-tape-ahf" "/system/vendor/sony-cassette/assets/tape-ahf.png" 644 || fail "Stage cassette-tape-ahf"
put "$TMP/files/cassette-tape-bhf" "/system/vendor/sony-cassette/assets/tape-bhf.png" 644 || fail "Stage cassette-tape-bhf"
put "$TMP/files/cassette-tape-chf" "/system/vendor/sony-cassette/assets/tape-chf.png" 644 || fail "Stage cassette-tape-chf"
put "$TMP/files/cassette-tape-duad" "/system/vendor/sony-cassette/assets/tape-duad.png" 644 || fail "Stage cassette-tape-duad"
put "$TMP/files/cassette-tape-jhf" "/system/vendor/sony-cassette/assets/tape-jhf.png" 644 || fail "Stage cassette-tape-jhf"
put "$TMP/files/cassette-tape-metal" "/system/vendor/sony-cassette/assets/tape-metal.png" 644 || fail "Stage cassette-tape-metal"
put "$TMP/files/cassette-tape-metal-master" "/system/vendor/sony-cassette/assets/tape-metal_master.png" 644 || fail "Stage cassette-tape-metal-master"
put "$TMP/files/cassette-tape-ucx-s" "/system/vendor/sony-cassette/assets/tape-ucx_s.png" 644 || fail "Stage cassette-tape-ucx-s"
put "$TMP/files/cassette-reels-chf" "/system/vendor/sony-cassette/assets/reels-chf.png" 644 || fail "Stage cassette-reels-chf"
put "$TMP/files/cassette-reels-metal-master" "/system/vendor/sony-cassette/assets/reels-metal_master.png" 644 || fail "Stage cassette-reels-metal-master"
"$BB" mkdir -p "$ROOT/ui/cassette" || fail "Cassette directories"
"$BB" chmod 755 "$ROOT/ui/cassette" || fail "Cassette directory permissions"
put "$TMP/files/cassette-tapes" "$ROOT/ui/cassette/Tapes.js" 644 || fail "Stage cassette-tapes"
put "$TMP/files/cassette-text" "$ROOT/ui/cassette/CassetteText.js" 644 || fail "Stage cassette-text"
put "$TMP/files/cassette-row" "$ROOT/ui/cassette/CassetteRow.qml" 644 || fail "Stage cassette-row"
put "$TMP/files/cassette-panel" "$ROOT/ui/cassette/CassettePanel.qml" 644 || fail "Stage cassette-panel"
put "$TMP/files/cassette-taperow" "$ROOT/ui/cassette/TapeRow.qml" 644 || fail "Stage cassette-taperow"
# r45 (owner's request): Sony's list edge glow on the port's own lists (ui/common/ListEdges.qml, with
# ListEdges.js for the rows), as Sony's lists show it
"$BB" mkdir -p "$ROOT/ui/common" || fail "Common UI directory"
"$BB" chmod 755 "$ROOT/ui/common" || fail "Common UI directory permissions"
put "$TMP/files/list-edges" "$ROOT/ui/common/ListEdges.qml" 644 || fail "Stage list-edges"
put "$TMP/files/list-edges-js" "$ROOT/ui/common/ListEdges.js" 644 || fail "Stage list-edges-js"
put "$TMP/files/option-marks-js" "$ROOT/ui/common/OptionMarks.js" 644 || fail "Stage option-marks-js"
put "$TMP/files/choice-row" "$ROOT/ui/common/ChoiceRow.qml" 644 || fail "Stage choice-row"
# r50: v1.5.1's Go to menu icon as a file (the option menu, 0x60eaae, needed its room for Look up lyrics)
put "$TMP/files/goto-icon" "$ROOT/ui/common/goto_icon.png" 644 || fail "Stage goto-icon"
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
"$BB" mkdir -p "$ROOT/ui/btrx" || fail "Bluetooth receiver directory"
"$BB" chmod 755 "$ROOT/ui/btrx" || fail "Bluetooth receiver directory permissions"
put "$TMP/files/bt-panel" "$ROOT/ui/btrx/BtReceiverPanel.qml" 644 || fail "Stage bt-panel"
put "$TMP/files/bt-button" "$ROOT/ui/btrx/TransportButton.qml" 644 || fail "Stage bt-button"
put "$TMP/files/btrx" "$PM/btrx" 755 || fail "Stage btrx"
put "$TMP/files/listsearch" "$PM/listsearch" 755 || fail "Stage listsearch"
put "$TMP/files/zhuyin-tones" "$PM/zhuyin-tones.bin" 644 || fail "Stage zhuyin-tones"
# NW-ZX300 port r14: Wi-Fi (wifid: setuid root, run by the player's group only).
"$BB" mkdir -p "$PM/wifi" "$ROOT/ui/wifi" || fail "Wi-Fi directories"
"$BB" chmod 755 "$PM/wifi" "$ROOT/ui/wifi" || fail "Wi-Fi directory permissions"
put "$TMP/files/wifid" "$PM/wifid" 4750 0:100 || fail "Stage wifid"
put "$TMP/files/wifi-mod-compat" "$PM/wifi/compat.ko" 644 || fail "Stage wifi-mod-compat"
put "$TMP/files/wifi-mod-cfg80211" "$PM/wifi/cfg80211.ko" 644 || fail "Stage wifi-mod-cfg80211"
put "$TMP/files/wifi-mod-wmt" "$PM/wifi/mtk_wmt_wifi_soc.ko" 644 || fail "Stage wifi-mod-wmt"
put "$TMP/files/wifi-mod-wlan" "$PM/wifi/wlan_mt.ko" 644 || fail "Stage wifi-mod-wlan"
put "$TMP/files/wifi-wpa-supplicant" "$PM/wifi/wpa_supplicant" 755 || fail "Stage wifi-wpa-supplicant"
put "$TMP/files/wifi-wpa-cli" "$PM/wifi/wpa_cli" 755 || fail "Stage wifi-wpa-cli"
put "$TMP/files/wifi-iw" "$PM/wifi/iw" 755 || fail "Stage wifi-iw"
put "$TMP/files/wifi-dhcp" "$PM/wifi/dhcp.sh" 755 || fail "Stage wifi-dhcp"
put "$TMP/files/wifi-state" "$ROOT/ui/wifi/WifiState.qml" 644 || fail "Stage wifi-state"
put "$TMP/files/wifi-rows" "$ROOT/ui/wifi/WifiRows.qml" 644 || fail "Stage wifi-rows"
put "$TMP/files/wifi-panel" "$ROOT/ui/wifi/WifiPanel.qml" 644 || fail "Stage wifi-panel"
put "$TMP/files/topbar-wifiglyph" "$ROOT/ui/topbar/WifiGlyph.qml" 644 || fail "Stage topbar-wifiglyph"
# NW-ZX300 port r16: the network player (netplayd runs as the player's own user).
"$BB" mkdir -p "$ROOT/ui/net/images" || fail "Network player directories"
"$BB" chmod 755 "$ROOT/ui/net" "$ROOT/ui/net/images" || fail "Network player directory permissions"
put "$TMP/files/netplayd" "$PM/netplayd" 755 || fail "Stage netplayd"
put "$TMP/files/net-state" "$ROOT/ui/net/NetState.qml" 644 || fail "Stage net-state"
put "$TMP/files/net-home" "$ROOT/ui/net/NetHome.qml" 644 || fail "Stage net-home"
put "$TMP/files/net-tiles" "$ROOT/ui/net/LibraryTiles.qml" 644 || fail "Stage net-tiles"
put "$TMP/files/net-row" "$ROOT/ui/net/NetRow.qml" 644 || fail "Stage net-row"
put "$TMP/files/net-nowbar" "$ROOT/ui/net/NowBar.qml" 644 || fail "Stage net-nowbar"
put "$TMP/files/net-nowplaying" "$ROOT/ui/net/NowPlaying.qml" 644 || fail "Stage net-nowplaying"
put "$TMP/files/net-music" "$ROOT/ui/net/MusicPanel.qml" 644 || fail "Stage net-music"
put "$TMP/files/net-receiver" "$ROOT/ui/net/ReceiverPanel.qml" 644 || fail "Stage net-receiver"
put "$TMP/files/net-img-music" "$ROOT/ui/net/images/net_music_normal.png" 644 || fail "Stage net-img-music"
put "$TMP/files/net-img-music-pressed" "$ROOT/ui/net/images/net_music_pressed.png" 644 || fail "Stage net-img-music-pressed"
# r43: the card emulator's Home tile (its icon, and its page over Home around ui/nfc/NfcPanel.qml).
put "$TMP/files/net-img-card" "$ROOT/ui/net/images/net_card_normal.png" 644 || fail "Stage net-img-card"
put "$TMP/files/net-img-card-pressed" "$ROOT/ui/net/images/net_card_pressed.png" 644 || fail "Stage net-img-card-pressed"
put "$TMP/files/net-nfc-page" "$ROOT/ui/net/NfcHomePage.qml" 644 || fail "Stage net-nfc-page"
put "$TMP/files/net-img-receiver" "$ROOT/ui/net/images/net_receiver_normal.png" 644 || fail "Stage net-img-receiver"
put "$TMP/files/net-img-receiver-pressed" "$ROOT/ui/net/images/net_receiver_pressed.png" 644 || fail "Stage net-img-receiver-pressed"
# NW-ZX300 port r19: YouTube sign-in: QuickJS-ng and yt-dlp's solver scripts for netplayd, the sign-in view.
"$BB" mkdir -p "$PM/yt-solver" || fail "Solver directory"
"$BB" chmod 755 "$PM/yt-solver" || fail "Solver directory permissions"
put "$TMP/files/qjs" "$PM/qjs" 755 || fail "Stage qjs"
put "$TMP/files/yt-solver-lib" "$PM/yt-solver/yt.solver.lib.min.js" 644 || fail "Stage yt-solver-lib"
put "$TMP/files/yt-solver-core" "$PM/yt-solver/yt.solver.core.min.js" 644 || fail "Stage yt-solver-core"
put "$TMP/files/net-signin" "$ROOT/ui/net/SignInView.qml" 644 || fail "Stage net-signin"
# NW-ZX300 port r24: row options and Up next.
put "$TMP/files/net-rowoptions" "$ROOT/ui/net/RowOptions.qml" 644 || fail "Stage net-rowoptions"
put "$TMP/files/net-queue" "$ROOT/ui/net/QueueView.qml" 644 || fail "Stage net-queue"
# NW-ZX300 port r26: sstrack (network player output through the Sony sound service).
put "$TMP/files/sstrack" "$PM/sstrack" 755 || fail "Stage sstrack"
# NW-ZX300 port r28: the hook the launcher preloads into the modified player.
put "$TMP/files/apphook" "$PM/libpm_apphook.so" 644 || fail "Stage apphook"
# NW-ZX300 port r36: DSEE Ultimate. The ZX500's engine and model first, then the shim the
# hagodaemon wrapper preloads into SoundServiceFw (it falls back to Sony's DSEE HX without them).
put "$TMP/files/dsee-engine" "$PM/dsee/audio.primary.icx1295.so" 644 || fail "Stage dsee-engine"
put "$TMP/files/dsee-model" "$PM/dsee/DseeAi.bin" 644 || fail "Stage dsee-model"
put "$TMP/files/dsee" "$ROOT/preload/SoundServiceFw.so" 644 || fail "Stage dsee"
# Awake while a computer is connected (r27's, from netplayd before): preloaded by the hagodaemon
# wrapper into Sony's USB system daemon, UsbMgrServiceFw (native/usbawake.cpp).
put "$TMP/files/usb-awake" "$ROOT/preload/UsbMgrServiceFw.so" 644 || fail "Stage usb-awake"
# r43: the card emulator: its FeliCa answers inside Sony's NfcService (the hagodaemon wrapper's
# preload; inert until a card is chosen), pmnfc (the bridge the launcher starts), the Settings row
# and page (ui/nfc), and /contents/NFC for the card files (the owner's; never removed).
put "$TMP/files/nfcemu" "$ROOT/preload/NfcService.so" 644 || fail "Stage nfcemu"
put "$TMP/files/pmnfc" "$PM/pmnfc" 755 || fail "Stage pmnfc"
"$BB" mkdir -p "$ROOT/ui/nfc/images" /contents/NFC || fail "Card emulator directories"
"$BB" chmod 755 "$ROOT/ui/nfc" "$ROOT/ui/nfc/images" || fail "Card emulator directory permissions"
put "$TMP/files/nfc-panel" "$ROOT/ui/nfc/NfcPanel.qml" 644 || fail "Stage nfc-panel"
put "$TMP/files/nfc-state" "$ROOT/ui/nfc/NfcState.qml" 644 || fail "Stage nfc-state"
put "$TMP/files/nfc-text" "$ROOT/ui/nfc/NfcText.js" 644 || fail "Stage nfc-text"
put "$TMP/files/nfc-add" "$ROOT/ui/nfc/NfcAddCard.qml" 644 || fail "Stage nfc-add"
put "$TMP/files/nfc-list-row" "$ROOT/ui/nfc/NfcListRow.qml" 644 || fail "Stage nfc-list-row"
put "$TMP/files/nfc-types" "$ROOT/ui/nfc/NfcTypes.js" 644 || fail "Stage nfc-types"
put "$TMP/files/nfc-img-felica" "$ROOT/ui/nfc/images/type_felica.png" 644 || fail "Stage nfc-img-felica"
put "$TMP/files/nfc-img-stat" "$ROOT/ui/nfc/images/stat_card_emu.png" 644 || fail "Stage nfc-img-stat"
put "$TMP/files/nfc-img-add" "$ROOT/ui/nfc/images/add_card.png" 644 || fail "Stage nfc-img-add"
put "$TMP/files/nfc-off" "$ROOT/ui/nfc/NfcOffNotice.qml" 644 || fail "Stage nfc-off"
put "$TMP/files/nfc-img-large" "$ROOT/ui/nfc/images/nfc_large.png" 644 || fail "Stage nfc-img-large"
# Its switch in Settings > Sound, and the DSEE HX screens relabelled while it is on.
put "$TMP/files/dsee-state" "$ROOT/ui/dsee/DseeState.qml" 644 || fail "Stage dsee-state"
put "$TMP/files/dsee-row" "$ROOT/ui/dsee/DseeRow.qml" 644 || fail "Stage dsee-row"
put "$TMP/files/dsee-page" "$ROOT/ui/dsee/DseePage.qml" 644 || fail "Stage dsee-page"
put "$TMP/files/dsee-text" "$ROOT/ui/dsee/DseeText.js" 644 || fail "Stage dsee-text"
# NW-ZX300 port r36: Patchman's text in Sony's language (English, Traditional Chinese, Japanese).
put "$TMP/files/i18n-tr" "$ROOT/ui/i18n/Tr.js" 644 || fail "Stage i18n-tr"
put "$TMP/files/i18n-patchman" "$ROOT/ui/i18n/PatchmanText.js" 644 || fail "Stage i18n-patchman"
put "$TMP/files/wifi-text" "$ROOT/ui/wifi/WifiText.js" 644 || fail "Stage wifi-text"
put "$TMP/files/net-text" "$ROOT/ui/net/NetText.js" 644 || fail "Stage net-text"
# NW-ZX300 port r41 packages what r39 and r40 installed on the player file by file.
# r39: Now Playing as Sony's player screen (swipes, level meter, loading mark, shuffle and repeat),
# Favorites, the mini bar and the power menu; pmlevel feeds the meter (netplayd starts it).
put "$TMP/files/net-swipe" "$ROOT/ui/net/Swipe.js" 644 || fail "Stage net-swipe"
put "$TMP/files/net-swipe-area" "$ROOT/ui/net/SwipeArea.qml" 644 || fail "Stage net-swipe-area"
put "$TMP/files/net-favorites" "$ROOT/ui/net/FavoritesView.qml" 644 || fail "Stage net-favorites"
put "$TMP/files/net-meter" "$ROOT/ui/net/DigitalMeter.qml" 644 || fail "Stage net-meter"
put "$TMP/files/net-loading" "$ROOT/ui/net/NetLoadingMark.qml" 644 || fail "Stage net-loading"
put "$TMP/files/net-minibar" "$ROOT/ui/net/NetMiniBar.qml" 644 || fail "Stage net-minibar"
put "$TMP/files/net-shuffle" "$ROOT/ui/net/NetShuffleButton.qml" 644 || fail "Stage net-shuffle"
put "$TMP/files/net-repeat" "$ROOT/ui/net/NetRepeatButton.qml" 644 || fail "Stage net-repeat"
put "$TMP/files/net-powermenu" "$ROOT/ui/net/PowerMenu.qml" 644 || fail "Stage net-powermenu"
put "$TMP/files/net-spectrum" "$ROOT/ui/net/SpectrumView.qml" 644 || fail "Stage net-spectrum"
put "$TMP/files/net-spectrum-js" "$ROOT/ui/net/Spectrum.js" 644 || fail "Stage net-spectrum-js"
put "$TMP/files/pmlevel" "$PM/pmlevel" 755 || fail "Stage pmlevel"
# r42: pmsplash, which makes the Nextman boot splash from Walkman One's own LOGO partition (below).
put "$TMP/files/pmsplash" "$PM/pmsplash" 755 || fail "Stage pmsplash"
# r40: Wi-Fi needed on the network pages, the 5 GHz mark, Bluetooth sound effects and the
# DSEE / DC Phase pages greyed on Bluetooth.
put "$TMP/files/net-nowifi" "$ROOT/ui/net/NetNoWifi.qml" 644 || fail "Stage net-nowifi"
put "$TMP/files/net-img-wifi-large" "$ROOT/ui/net/images/net_wifi_large.png" 644 || fail "Stage net-img-wifi-large"
put "$TMP/files/wifi-fivemark" "$ROOT/ui/wifi/WifiFiveMark.qml" 644 || fail "Stage wifi-fivemark"
put "$TMP/files/dsee-bt-effects" "$ROOT/ui/dsee/BtEffectsRow.qml" 644 || fail "Stage dsee-bt-effects"
put "$TMP/files/dsee-bt-state" "$ROOT/ui/dsee/BtState.qml" 644 || fail "Stage dsee-bt-state"
put "$TMP/files/dsee-bt-unavailable" "$ROOT/ui/dsee/BtUnavailable.qml" 644 || fail "Stage dsee-bt-unavailable"
# r40: llusbdac, the USB DAC path (its loader setuid root, run by the player's group only), and
# the USB DAC screen's parts.
put "$TMP/files/llusbdac" "$PM/llusbdac" 4750 0:100 || fail "Stage llusbdac"
put "$TMP/files/llusbdac-ko" "$PM/llusbdac.ko" 644 || fail "Stage llusbdac-ko"
# r42: pmboost, the CPU at its top speed while the screen is touched (setuid root, run by the player's
# group only; it reads the touch panel and leaves root at once).
put "$TMP/files/pmboost" "$PM/pmboost" 4750 0:100 || fail "Stage pmboost"
# r44: the ZX300 kernel settings (flash I/O), started at boot by the boot guard.
put "$TMP/files/kernel-tune" "$PM/kernel-tune.sh" 755 || fail "Stage kernel-tune"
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
put "$TMP/files/hold-keys" "$ROOT/ui/settings/HoldKeys.qml" 644 || fail "Stage hold-keys"
put "$TMP/files/nfc-splash" "$ROOT/ui/nfc/NfcSplash.qml" 644 || fail "Stage nfc-splash"
put "$TMP/files/net-lyrics" "$ROOT/ui/net/LyricsView.qml" 644 || fail "Stage net-lyrics"
# r50: timed lyrics for Sony's player: Look up lyrics (its options), Display Lyrics as the network
# player's Lyrics page, and the lyrics mark for songs with timed lyrics (ui/lyrics)
"$BB" mkdir -p "$ROOT/ui/lyrics" || fail "Lyrics directory"
"$BB" chmod 755 "$ROOT/ui/lyrics" || fail "Lyrics directory permissions"
put "$TMP/files/lyrics-lookup" "$ROOT/ui/lyrics/LyricsLookup.qml" 644 || fail "Stage lyrics-lookup"
put "$TMP/files/lyrics-sync" "$ROOT/ui/lyrics/SyncLyrics.qml" 644 || fail "Stage lyrics-sync"
put "$TMP/files/lyrics-icon" "$ROOT/ui/lyrics/lookup.png" 644 || fail "Stage lyrics-icon"
put "$TMP/files/lyrics-mark" "$ROOT/ui/lyrics/LyricsMark.qml" 644 || fail "Stage lyrics-mark"
put "$TMP/files/net-downloads-entry" "$ROOT/ui/net/DownloadsEntry.qml" 644 || fail "Stage net-downloads-entry"
put "$TMP/files/net-download-mark" "$ROOT/ui/net/DownloadMark.qml" 644 || fail "Stage net-download-mark"
# r41: Settings > Device information: the header and the credits (ui/info).
"$BB" mkdir -p "$ROOT/ui/info/images" || fail "Device information directory"
"$BB" chmod 755 "$ROOT/ui/info" "$ROOT/ui/info/images" || fail "Device information directory permissions"
put "$TMP/files/info-header" "$ROOT/ui/info/InfoHeader.qml" 644 || fail "Stage info-header"
put "$TMP/files/info-credits" "$ROOT/ui/info/InfoCredits.qml" 644 || fail "Stage info-credits"
put "$TMP/files/info-text" "$ROOT/ui/info/InfoText.js" 644 || fail "Stage info-text"
put "$TMP/files/info-version" "$ROOT/ui/info/InfoVersion.js" 644 || fail "Stage info-version"
put "$TMP/files/info-art" "$ROOT/ui/info/images/zx300_line.png" 644 || fail "Stage info-art"
put "$TMP/files/info-wordmark" "$ROOT/ui/info/images/nextman_wordmark.png" 644 || fail "Stage info-wordmark"
# A reinstall lets the loader try again after a load that did not finish (llusbdac.failed blocks it until then).
"$BB" rm -f "$STATE/llusbdac.failed" "$STATE/llusbdac.loading" || echo "WARN: llusbdac load marks not cleared"
# r40: Sony's screen table gains SettingTop on its player's eight sound pages, so Settings opens from
# them directly. Only Sony's own table is edited (owner and mode kept); Sony's copy stays as .pm-orig
# for remove.sh. Any other table is left alone, and NetHome goes through the player screen instead.
put "$TMP/files/screen-settings-sed" "$PM/ScreenSettings-settingtop.sed" 644 || fail "Stage screen-settings-sed"
SCREENS=$BIN/ScreenSettings.json
SCREENS_SONY=c090631ef9e333dfbab65717969316804380cb01253ec36b9bc0566249c4cc57
SCREENS_PM=2e5d73b290741298d287f8baba481716db794639c4a066f8ecf170fb5525574d
if hash_is "$SCREENS" "$SCREENS_SONY"; then
    if { hash_is "$SCREENS.pm-orig" "$SCREENS_SONY" || "$BB" cp -p "$SCREENS" "$SCREENS.pm-orig"; } &&
       "$BB" cp -p "$SCREENS" "$SCREENS.peq-tmp" &&
       "$BB" sed -f "$PM/ScreenSettings-settingtop.sed" "$SCREENS" > "$SCREENS.peq-tmp" &&
       hash_is "$SCREENS.peq-tmp" "$SCREENS_PM" &&
       "$BB" mv -f "$SCREENS.peq-tmp" "$SCREENS"; then
        echo "screens: Settings added to the player's sound pages"
    else
        "$BB" rm -f "$SCREENS.peq-tmp"
        echo "WARN: Sony's screen table left unchanged"
    fi
elif hash_is "$SCREENS" "$SCREENS_PM"; then
    echo "screens: Settings already on the player's sound pages"
else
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
# r45: the tape and reels for each format (ui/cassette/Tapes.js), Wampy's to begin with; kept on
# reinstall and removal, as the switch is.
if [ ! -e "$STATE/runtime/cassette-skins.txt" ]; then
    printf '%s\n' 'mp3_128 chf chf' 'mp3_160 bhf other' 'mp3_256 ahf other' 'mp3_320 jhf other' 'flac ucx other' 'aiff ucx_s other' 'pcm duad other' 'hires metal other' 'dsd metal_master metal_master' > "$STATE/runtime/cassette-skins.txt" || fail "Default cassette tapes"
fi
"$BB" chmod 666 "$STATE/runtime/cassette-skins.txt" || fail "Cassette tape permissions"
if [ ! -e "$STATE/runtime/dsee-ultimate.txt" ]; then
    echo 1 > "$STATE/runtime/dsee-ultimate.txt" || fail "Default DSEE Ultimate selection"
fi
"$BB" chmod 666 "$STATE/runtime/dsee-ultimate.txt" || fail "DSEE Ultimate preference permissions"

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
echo "Patchman v1.5.1 (NW-ZX300 port r43)" > "$PM/version.txt" || fail "Version receipt"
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
