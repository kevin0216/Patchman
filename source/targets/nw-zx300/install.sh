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
WRAPPER_SHA=74715c1c09cdb0c7b034e4b3629eebb04ed49054748e4e60f6101c8f2e8d6e57
BOOT_SHA=80a34a619b77165ba66018cc845c7f0ba24b21774caab303c2264c2b4bf9323c
LAUNCH_SHA=7e9e4d9ac22a0998e40e7443acb443444e940efb5ea7499dd68e27c17769daac
BUILD_ID=29531c4aef554c17a01bac2eea8d9f8d86201bb417673f40dafb67d59d6e0eeb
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
        hash_is "$BIN/hagodaemon" "$WRAPPER_SHA" || return 1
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

known_dsee() {
  hash_is "$1" "6fe3ecd578fe598c8995ec150e894a8cbc2e7b726ba29c21ee8b19143275e05a" && return 0
  hash_is "$1" "c1104023432a825e18d4e1270cd03ed35ad633a606e914fc6af5b5b34e2a32af" && return 0
  hash_is "$1" "e56b5ba74f07a8c6e3cd5ac847739bf3d3c8be74b9654431916a598f470a4cf2" && return 0
  return 1
}

known_player() {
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
echo "Patchman v1.5.1 full installer (NW-ZX300 port r38)"
PM=/system/vendor/patchman
CFG=$BIN/HgrmMediaPlayerApp.appcfg
TMP=/data/patchman-install-stage
ARCHIVE_STAGE=/contents/.patchman-install-stage
MUTATED=0
STAGING_READY=0
ARCHIVE_READY=0
fail() {
    echo "ERROR: $*"
    RECOVERY_NEEDED=0
    if [ "$MUTATED" = 1 ]; then
        restore_if_changed "$TMP/before-config" "$CFG" 644 || { echo "ERROR: config rollback failed"; RECOVERY_NEEDED=1; }
        restore_if_changed "$TMP/before-daemon" "$BIN/hagodaemon" 755 0:2000 || { echo "ERROR: daemon rollback failed"; RECOVERY_NEEDED=1; }
        restore_if_changed "$TMP/before-boot" "$BOOT" 755 || { echo "ERROR: boot rollback failed"; RECOVERY_NEEDED=1; }
    fi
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
    "$BB" grep -q '^name: HgrmMediaPlayerApp$' "$1" && "$BB" grep -Eq '^command: (HgrmMediaPlayerApp|/system/vendor/sony/bin/HgrmMediaPlayerApp)$' "$1"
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
{ hash_is "$BIN/hagodaemon" "$ORIGINAL_HAGO" || hash_is "$BIN/hagodaemon" "$WRAPPER_SHA"; } || fail "Unknown audio dispatcher; Wampy/other wrappers not supported"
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
if [ -e "$ROOT/libsony_peq.so" ]; then hash_is "$ROOT/libsony_peq.so" "38d0fadda997b6b94c8785083436218d722dd1c4831d9c3ed8c20f04bedcdb5d" || fail "Unknown existing shim"; fi
if [ -e "$ROOT/sony-peq-profile" ]; then hash_is "$ROOT/sony-peq-profile" "590d77e4aa4ba1ce750a307283d31d3b41a6dbb8c79b3e711543393009b4ae5a" || fail "Unknown existing profile"; fi
if [ -e "$ROOT/sony-peq-ui" ]; then hash_is "$ROOT/sony-peq-ui" "d4a7936da4e8b6d1a389ef19db1b861f5eb897d33ed116e56c947e6c5b0ce5b0" || fail "Unknown existing ui-helper"; fi
# r36: sony-peq/preload/SoundServiceFw.so is the wrapper's per-service preload; only Patchman's DSEE Ultimate shim is replaced.
if [ -e "$ROOT/preload/SoundServiceFw.so" ]; then known_dsee "$ROOT/preload/SoundServiceFw.so" || fail "Unknown existing SoundServiceFw preload"; fi
[ ! -f "$TMP/RECOVERY_REQUIRED" ] && [ ! -f "$ARCHIVE_STAGE/work/RECOVERY_REQUIRED" ] || fail "Pending recovery snapshots require review"
[ ! -L "$TMP" ] || fail "Unexpected staging symlink"
"$BB" rm -rf "$TMP" || fail "Clear previous staging directory"
[ ! -L "$ARCHIVE_STAGE" ] || fail "Unexpected archive staging symlink"
"$BB" rm -rf "$ARCHIVE_STAGE" || fail "Clear previous archive staging"
require_space /data 4096
require_space /system 49587
require_space /contents 16397
"$BB" mkdir -p "$ARCHIVE_STAGE" || fail "Archive staging directory"
ARCHIVE_READY=1
UPG="/contents/$(nvpstr ufn).UPG"
fwpchk -f "$UPG" -c -2 "$ARCHIVE_STAGE/bundle.raw" || fail "Extract bundle"
BUNDLE_HASH="$("$BB" head -c 16799463 "$ARCHIVE_STAGE/bundle.raw" | "$BB" sha256sum | "$BB" cut -d' ' -f1)"
[ "$BUNDLE_HASH" = '66f71632bc8697ed437002a06ad7f33ed9198fd9a6c929037c9409e03a6788ec' ] || fail "Bundle checksum"
STREAM_OK=0
if "$BB" head -c 16799463 "$ARCHIVE_STAGE/bundle.raw" 2>/dev/null | "$BB" tar -xzOf - queue-cache > "$ARCHIVE_STAGE/probe" 2>/dev/null; then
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
    require_space /data 32521
    echo "mode: ext4 fallback; tar stdout unavailable or contents space limited"
fi
"$BB" mkdir -p "$TMP" || fail "Temporary directory"
STAGING_READY=1
if [ "$MODE" = data ]; then "$BB" chmod 700 "$TMP" || fail "Staging permissions"; fi
"$BB" mkdir -p "$TMP/files" || fail "Bundle directory"
if [ "$MODE" = contents ]; then
    for member in shim profile ui-helper guard panel queue-cache log-policy goto-navigator goto-logic goto-native goto-status goto-target audio-path audio-path-labels cassette preferences tape reels wrapper boot original-daemon original-boot gate year-shim year-builder year-view year-exec year-js year-status photo-view photo-component player launcher sort-panel topbar-batteryindicator topbar-batterystate topbar-headerlayout topbar-nativebatteryicon topbar-nativeglyph topbar-playbackglyph topbar-rightcluster topbar-speakerglyph continuous-title list-search all-tracks bt-panel bt-button btrx listsearch zhuyin-js zhuyin-keyboard zhuyin-key zhuyin-tones wifid wifi-mod-compat wifi-mod-cfg80211 wifi-mod-wmt wifi-mod-wlan wifi-wpa-supplicant wifi-wpa-cli wifi-iw wifi-dhcp wifi-state wifi-rows wifi-panel topbar-wifiglyph netplayd net-state net-home net-tiles net-row net-nowbar net-nowplaying net-music net-receiver net-img-music net-img-music-pressed net-img-receiver net-img-receiver-pressed qjs yt-solver-lib yt-solver-core net-signin net-rowoptions net-queue sstrack apphook dsee dsee-engine dsee-model dsee-state dsee-row dsee-page dsee-text i18n-tr i18n-patchman wifi-text net-text; do
        "$BB" head -c 16799463 "$ARCHIVE_STAGE/bundle.raw" | "$BB" tar -xzOf - "$member" > "$TMP/files/$member" || fail "Extract member: $member"
    done
else
    "$BB" head -c 16799463 "$ARCHIVE_STAGE/bundle.raw" | "$BB" tar -xzf - -C "$TMP/files" || fail "Unpack bundle"
fi
"$BB" rm -f "$ARCHIVE_STAGE/bundle.raw" || fail "Release archive"
hash_is "$TMP/files/sort-panel" "15a24491245da4a4bb474efc7e58b130d7d792cc74acc77108cc6478a2126918" || fail "Payload checksum: sort-panel"
hash_is "$TMP/files/topbar-batteryindicator" "217cbc553727c5ac10d875e421f4bbea6a51ade4099b65265500f746b4a6151b" || fail "Payload checksum: topbar-batteryindicator"
hash_is "$TMP/files/topbar-batterystate" "d26a307ef096be8110a22822450e4de2c9f5cd521254e34c52c6eace132ae658" || fail "Payload checksum: topbar-batterystate"
hash_is "$TMP/files/topbar-headerlayout" "a2dfdd2bd754335c66ba2b0cd49040b46b2fd9734809b6a6ae50d220cfa6c8af" || fail "Payload checksum: topbar-headerlayout"
hash_is "$TMP/files/topbar-nativebatteryicon" "9c8e6a71c9532c2be705340ab69c87507f677bbbc19849fe9c5e636e1932eaf6" || fail "Payload checksum: topbar-nativebatteryicon"
hash_is "$TMP/files/topbar-nativeglyph" "6c5d1ce281c85d0f3ea79e86fc693f614a05b3981df7883ecf1801f064bf20d0" || fail "Payload checksum: topbar-nativeglyph"
hash_is "$TMP/files/topbar-playbackglyph" "ccdf1c99878fee58963f8a2de16836b6a3b8ce9f8335b2dc5d3d38e30b4ba638" || fail "Payload checksum: topbar-playbackglyph"
hash_is "$TMP/files/topbar-rightcluster" "6973198cd56cea1599b7c66acd4b04a07b61ef16a85656301f1e018188d8639f" || fail "Payload checksum: topbar-rightcluster"
hash_is "$TMP/files/topbar-speakerglyph" "3714c03b67c2d808b35596b0bc54b4384a70ceae8da6481dacf1737d91af695c" || fail "Payload checksum: topbar-speakerglyph"
hash_is "$TMP/files/list-search" "158cda4a6982225f314baf6e2593bf8d4c481eb6aa176e460391f966546119ea" || fail "Payload checksum: list-search"
hash_is "$TMP/files/all-tracks" "2c1482c24e2dd4ca50ada6e7cd5f21300288f71a84f7bfb9e1fbb8aca0d6b768" || fail "Payload checksum: all-tracks"
hash_is "$TMP/files/bt-panel" "174fa7f769e49c6ee68d40abd90c8f17aa257776081d753775eaedbd9712cd4a" || fail "Payload checksum: bt-panel"
hash_is "$TMP/files/bt-button" "50862c2cf02b858a2728999bc51ec72fdc2bdf83a5fcc9d2f7f35caecc6bcf66" || fail "Payload checksum: bt-button"
hash_is "$TMP/files/btrx" "96db5b13be2b9799cd5b543ae867334b0a2f10087c84b35939e1e9a9d67ba22d" || fail "Payload checksum: btrx"
hash_is "$TMP/files/listsearch" "cb5f621a57652657d8ffe9d2c1168cd7e62d1d4dd93c60bb8bc4853e484be98a" || fail "Payload checksum: listsearch"
hash_is "$TMP/files/zhuyin-js" "4a0666b9077fe4c6c22d64e058aa110d3494a0fb82ce7261e1f07f9e8472f01c" || fail "Payload checksum: zhuyin-js"
hash_is "$TMP/files/zhuyin-keyboard" "7e37efb1712c3368e6a7ab4114cf44d64cd71edb9b52b788cea677ff974b4fe1" || fail "Payload checksum: zhuyin-keyboard"
hash_is "$TMP/files/zhuyin-key" "843c0423d488ed895ddf7810c2b1d6c005217aa49e7920dc524de78a9fa2d9ad" || fail "Payload checksum: zhuyin-key"
hash_is "$TMP/files/zhuyin-tones" "66a67dc0f78f868b6aa42e9ecaf14938241534b3763aa254ecdc518e0c29f2e4" || fail "Payload checksum: zhuyin-tones"
hash_is "$TMP/files/wifid" "de1bda5243b52a20cb35bb68fe64e1285f03a634f5ce54ee02a982580b6b17ee" || fail "Payload checksum: wifid"
hash_is "$TMP/files/wifi-mod-compat" "760bc06fedf4ee96e733ac15b3726ff7584b97a16c57c5987c6832cfb489925a" || fail "Payload checksum: wifi-mod-compat"
hash_is "$TMP/files/wifi-mod-cfg80211" "59d2aabcc03df154d62ca010f41c729b2ff171486f716c3b13f9bf1bc38ff221" || fail "Payload checksum: wifi-mod-cfg80211"
hash_is "$TMP/files/wifi-mod-wmt" "924c5432bb5dfe583e74168117a08aab62e35f2c9e398d1397dedc374993f253" || fail "Payload checksum: wifi-mod-wmt"
hash_is "$TMP/files/wifi-mod-wlan" "105daedc705a14dbdf565fc036699d9076d5ef1eebca6f0532f95af3fa90087e" || fail "Payload checksum: wifi-mod-wlan"
hash_is "$TMP/files/wifi-wpa-supplicant" "27e35b4b4958fee9c8603608db064271022bc90f7c1a25742fe065872522a08e" || fail "Payload checksum: wifi-wpa-supplicant"
hash_is "$TMP/files/wifi-wpa-cli" "9b9d070f968ca89b1860e930de9e71de5f699a1d94856fec090fe2d46271f7eb" || fail "Payload checksum: wifi-wpa-cli"
hash_is "$TMP/files/wifi-iw" "85686d6574031b9b428734b2a248dddb43c4138fd80e5c6df3f9dab587d74196" || fail "Payload checksum: wifi-iw"
hash_is "$TMP/files/wifi-dhcp" "9b91a3bc30062c42f46d25d8d12940bf084330bc53e641b44221f84759750742" || fail "Payload checksum: wifi-dhcp"
hash_is "$TMP/files/wifi-state" "01b60104eda474c8916c4abe14e62a35de0561fe5912669fc38d4a1634fde465" || fail "Payload checksum: wifi-state"
hash_is "$TMP/files/wifi-rows" "238bc4242a002b34cb6f1124052bd3e588f35ebc99a1b0929ec99902047043aa" || fail "Payload checksum: wifi-rows"
hash_is "$TMP/files/wifi-panel" "24b8591dc045bfdc0c85d684c3f31b51378d4410c2d286d905b754782c4bcf8d" || fail "Payload checksum: wifi-panel"
hash_is "$TMP/files/topbar-wifiglyph" "13a6952fc9a58192593780084321ced3e3a93e9d483c1be302872c2ce4196624" || fail "Payload checksum: topbar-wifiglyph"
hash_is "$TMP/files/netplayd" "87bae9cf4bf284734e058397fd2ab3d515cd04dbdc67f4cc8e8548c8dce0409e" || fail "Payload checksum: netplayd"
hash_is "$TMP/files/net-state" "2f61ad34269c96064f8a61c21b817ec2613d0b25408cceeb9e2623bfb338820f" || fail "Payload checksum: net-state"
hash_is "$TMP/files/net-home" "8f2d3509076c90a8ec5f6884ee86a5f3e9b6448dcf1cda5c15b4f208029cdbff" || fail "Payload checksum: net-home"
hash_is "$TMP/files/net-tiles" "5a3a89e391d0394ba85782023a1a30645afce37dca41b75c70f384647f3cd7c9" || fail "Payload checksum: net-tiles"
hash_is "$TMP/files/net-row" "df4147866eaeb12a1ea301e487fad20cb3f012b809cdbbbe4dcfc01423848bcd" || fail "Payload checksum: net-row"
hash_is "$TMP/files/net-nowbar" "52b44cb6c502dd27e1a6b310db0729af116d9cede4427723ca23db1d5f40382e" || fail "Payload checksum: net-nowbar"
hash_is "$TMP/files/net-nowplaying" "b64dde2498bb5ce1075ff1782ca752a0e4db9fc40a53c1bb025c3bb6e328eb57" || fail "Payload checksum: net-nowplaying"
hash_is "$TMP/files/net-music" "0efc634175b650815fd07df098b36ad40e2884e127ac808d518b71baa24e4ba5" || fail "Payload checksum: net-music"
hash_is "$TMP/files/net-receiver" "88de0f0ded0e116cac9048b75f20363b953f2b31d8d30344ade9b88511d0c722" || fail "Payload checksum: net-receiver"
hash_is "$TMP/files/net-img-music" "d558df3384dd06c3b5898fa80f6658c58c00281c0ddb15cce7e8a7cf2355b759" || fail "Payload checksum: net-img-music"
hash_is "$TMP/files/net-img-music-pressed" "0ad33216783a0c56d50724cbc14efe3596c9fbb81edc5921a63456b0a4360f7e" || fail "Payload checksum: net-img-music-pressed"
hash_is "$TMP/files/net-img-receiver" "bccfc4c11f0c18e8efd602a40ece8145412d6f219e061dba7ddb07e275b5a57f" || fail "Payload checksum: net-img-receiver"
hash_is "$TMP/files/net-img-receiver-pressed" "ec6cecf751911156fa7510542d826a763a3956b916b119ac91c355421150918b" || fail "Payload checksum: net-img-receiver-pressed"
hash_is "$TMP/files/qjs" "c05f7a54b94806567d6ab9f72edcbe985433ad974e6eda8a7cbc52fe4328fa46" || fail "Payload checksum: qjs"
hash_is "$TMP/files/yt-solver-lib" "c55987fe697e5b9ee18830163f7af85327e9bb5c3e674b969d38c8d205eaa577" || fail "Payload checksum: yt-solver-lib"
hash_is "$TMP/files/yt-solver-core" "18da6ce0758b416e7ae645084f4f8801f9f9d59d6c477c05eaa0ff94ebd8cc00" || fail "Payload checksum: yt-solver-core"
hash_is "$TMP/files/net-signin" "7a68e1dd06918c8c0e453984a3a4e8c194b0bad49088d14a5fe3c144fd2ecab8" || fail "Payload checksum: net-signin"
hash_is "$TMP/files/net-rowoptions" "e41f3e799349553c7c8d27e8de70565c22e64cc22cec2a02750e524f16abf965" || fail "Payload checksum: net-rowoptions"
hash_is "$TMP/files/net-queue" "9db19f8951883860c38f34cfcf82cc29d90a5371bbb07ca25d83a9c357f2d336" || fail "Payload checksum: net-queue"
hash_is "$TMP/files/sstrack" "c47c9b446a25561ca1965041f16e2d999867056de61166d717374201efee448d" || fail "Payload checksum: sstrack"
hash_is "$TMP/files/apphook" "e5b5a632a4f343751f488a3a19b963ecbd2adc20467b1b9943bc3f50fc377cc1" || fail "Payload checksum: apphook"
hash_is "$TMP/files/dsee" "6fe3ecd578fe598c8995ec150e894a8cbc2e7b726ba29c21ee8b19143275e05a" || fail "Payload checksum: dsee"
hash_is "$TMP/files/dsee-engine" "dfd3481e5be322f306acef4fac08ce85b204821570597e72c541a1978ce305b8" || fail "Payload checksum: dsee-engine"
hash_is "$TMP/files/dsee-model" "dfc87d4b071c8b6a295690daefc2df889e827c393ae0411d54bcd14d5d3956f4" || fail "Payload checksum: dsee-model"
hash_is "$TMP/files/dsee-state" "f61a85bc02427912367c469c368fd773bf99f078c6a21b431a22263b87f61e5c" || fail "Payload checksum: dsee-state"
hash_is "$TMP/files/dsee-row" "ea84b6c632de68b9c59c0b523138c094c09b4469fba9d09f8f50f99448b57ff8" || fail "Payload checksum: dsee-row"
hash_is "$TMP/files/dsee-page" "184c63a409760457cb4669634b212db37a800729b601aa7a38b9b9615257beab" || fail "Payload checksum: dsee-page"
hash_is "$TMP/files/dsee-text" "9b8da16e225ed6e0ad5f427868d2feeb35054acfae5b5559775782d963ca5630" || fail "Payload checksum: dsee-text"
hash_is "$TMP/files/i18n-tr" "1eec0eca1ecc5b36285f201adc23f3a7a4e3ce85da0dd5a5cf0e5539392a3c00" || fail "Payload checksum: i18n-tr"
hash_is "$TMP/files/i18n-patchman" "5a397f75b46c16a8c858b825c06783a7343fc76cfa85fd07afc55960ada378ec" || fail "Payload checksum: i18n-patchman"
hash_is "$TMP/files/wifi-text" "1c27b8923899dcf86e8b8509e23ac5be460bee1adbd3881641418f0e70274d97" || fail "Payload checksum: wifi-text"
hash_is "$TMP/files/net-text" "189d29a361a2891e132894da6cdf5b8643ffed85bb728c0ea71a9ced1c911768" || fail "Payload checksum: net-text"
hash_is "$TMP/files/shim" "38d0fadda997b6b94c8785083436218d722dd1c4831d9c3ed8c20f04bedcdb5d" || fail "Payload checksum: shim"
hash_is "$TMP/files/profile" "590d77e4aa4ba1ce750a307283d31d3b41a6dbb8c79b3e711543393009b4ae5a" || fail "Payload checksum: profile"
hash_is "$TMP/files/ui-helper" "d4a7936da4e8b6d1a389ef19db1b861f5eb897d33ed116e56c947e6c5b0ce5b0" || fail "Payload checksum: ui-helper"
hash_is "$TMP/files/guard" "41da865dd8395ffad28121d9ddd51eec5c79fe0ed1ab7d95bcc909b1b707ff0e" || fail "Payload checksum: guard"
hash_is "$TMP/files/panel" "193f65160f1be89a7dce0026ff6153bd0cd5d51a6b2af2bc76aefe8e57e7efdf" || fail "Payload checksum: panel"
hash_is "$TMP/files/queue-cache" "651027e7d13f1d5752a21c9077633b406ff1fc250a5efa6fbb616996f3f82ea3" || fail "Payload checksum: queue-cache"
hash_is "$TMP/files/log-policy" "ed5454ff1302dd0b61f03cb566006ec4d861e61d8e842b918b907e57c64d5d79" || fail "Payload checksum: log-policy"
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
hash_is "$TMP/files/wrapper" "74715c1c09cdb0c7b034e4b3629eebb04ed49054748e4e60f6101c8f2e8d6e57" || fail "Payload checksum: wrapper"
hash_is "$TMP/files/boot" "80a34a619b77165ba66018cc845c7f0ba24b21774caab303c2264c2b4bf9323c" || fail "Payload checksum: boot"
hash_is "$TMP/files/original-daemon" "fe4adf07775dc447c18a22a63fb0b59168cce9159bfc509d122ae3d991248a85" || fail "Payload checksum: original-daemon"
hash_is "$TMP/files/original-boot" "7675f7d234b0abadf2909f2e9a274d51fe1d02620d776c4ac6d2ce865ecac358" || fail "Payload checksum: original-boot"
hash_is "$TMP/files/gate" "376310df505b7c2089d915607da45fabd871dea10972915bbc9d3d50846a40cd" || fail "Payload checksum: gate"
hash_is "$TMP/files/continuous-title" "f9fa5582fbdc7ca0a0069f356b714a68b667571e861f6496f5ba15898e1de64f" || fail "Payload checksum: continuous-title"
hash_is "$TMP/files/player" "3f5c6bbdf867f4cf0d1ac3a2b1b71d9fb3475e28edd30c06d8bd1153f69ed19c" || fail "Payload checksum: player"
hash_is "$TMP/files/launcher" "fb4d829347c7599bfce185d2cb80cf1b54a0c79dfdcdf984dcde1a6de58bbce8" || fail "Payload checksum: launcher"

hash_is "$TMP/files/year-shim" "c494f7a5ab5ee3694de0e3d4ad128dafce9a0f7da6c2b7b3eb8559c6111bd6d3" || fail "Payload checksum: year-shim"
hash_is "$TMP/files/year-builder" "152ba6169bf20f434fe1a7cb4f4dc7d53433a61cb9a0da0d9339359690725150" || fail "Payload checksum: year-builder"
hash_is "$TMP/files/year-view" "75a47ea8ae1acc4644f2b30260e993bfc1a7b7264db660ac6ecb8af91cc4e07e" || fail "Payload checksum: year-view"
hash_is "$TMP/files/year-exec" "5be6786d5ce459646ed0c393d6f4b2dbcd4750ce1fbc5c5970dbf9b1f2e7118c" || fail "Payload checksum: year-exec"
hash_is "$TMP/files/year-js" "11749fa796d1aaeadc7b2c4ecdf12b8fdf7f7fab69af7cc7b25c5cccc42cddd8" || fail "Payload checksum: year-js"
hash_is "$TMP/files/year-status" "7919ecd8cc34fa7a9f9aef73a9c0144d4c5ad79d169ed59d80eb395e4ed4b75a" || fail "Payload checksum: year-status"

hash_is "$TMP/files/photo-view" "e176552638e171535c442e29ee6f7ac0fed8b64568c541fb67b39b971f12d836" || fail "Payload checksum: photo-view"
hash_is "$TMP/files/photo-component" "67f98364331017c2850d49ce3a4783e68369b38f6c6d215131983dcc02d43f02" || fail "Payload checksum: photo-component"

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
echo "Patchman v1.5.1 (NW-ZX300 port r38)" > "$PM/version.txt" || fail "Version receipt"
MUTATED=0
"$BB" rm -f /system/vendor/sony-peq/ui/QueueDiagnostic.qml /data/sony-peq/runtime/queue-diagnostic.json /data/sony-peq/runtime/queue-root.json /data/sony-peq/runtime/queue-component.json /contents/sony_queue_diagnostic.json /contents/sony_queue_root.json /contents/sony_queue_component.json /contents/sony_queue_launcher.txt || echo "WARN: diagnostic cleanup incomplete"
"$BB" rm -rf "$TMP" || echo "WARN: could not remove staging files"
"$BB" rm -rf "$ARCHIVE_STAGE" || echo "WARN: could not remove archive staging"
sync
echo "SUCCESS: Patchman full installer completed on NW-ZX300; existing profiles and preferences preserved"
echo "First cable-free start: play wired PCM/FLAC audio before restarting again; USB boots defer this check"
