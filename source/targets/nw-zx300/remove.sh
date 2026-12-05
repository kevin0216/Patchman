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
# NW-ZX300 port: see targets/nw-zx300/install.sh for why these hashes hold.
PLAYER_BASE=f515f75e48e84460c18707e5408c6c09c26a77a13deccdee23e220dc81f49124
PLAYER_WAMPY_CUE=deb5e30faf7854894729583d34da67ea63f7f526d1180591209b89abc169b2e1
PLAYER_NPAUDIO=1ab88b1fd7287fc4489f1de56940b4f189d2ddb16e1864fc2a06b8a2d072d0f1
ZX300_MARKER=/system/etc/.mod/stockrevert/StockRevert_Walkman_One_ZX300.exe
W1_PLAYER=/system/etc/.mod/HgrmMediaPlayerApp_n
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
exec >>/contents/Patchman-remove.log 2>&1
echo "Patchman remover - restore Walkman One (NW-ZX300 port r43)"
PM=/system/vendor/patchman
CFG=$BIN/HgrmMediaPlayerApp.appcfg
# r41: Sony's update screen, as in install.sh: fwpchk fills the bar to 10% while it checks this
# package, and progress N moves it on to N% with the updater's own fwfb -p FROM TO, in the
# background and silently; without fwfb it does nothing. A failed removal leaves the bar.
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
mount -t ext4 -o rw /emmc@android /system 2>/dev/null || :
mount -o remount,rw /emmc@android /system 2>/dev/null || :
album_mount_data || fail "Data partition unavailable"
ZX300_STATE="$(zx300_preflight "$ZX300_MARKER" "$W1_PLAYER" "$BIN/HgrmMediaPlayerApp")"
echo "target: NW-ZX300 / Walkman One for ZX300; player state: $ZX300_STATE"
# Removal only restores files Patchman changed, each behind its own hash check,
# so a missing model marker is reported but does not block it.
[ "$ZX300_STATE" != not-zx300 ] || echo "WARN: Walkman One for ZX300 marker not found; continuing with hash checks"
{ hash_is "$BIN/HgrmMediaPlayerApp" "$PLAYER_BASE" || hash_is "$BIN/HgrmMediaPlayerApp" "$PLAYER_WAMPY_CUE"; } || fail "Original player unavailable"
hash_is "$PM/backup/hagodaemon" "$ORIGINAL_HAGO" || fail "Native daemon backup mismatch"
hash_is "$PM/backup/bootswitcher.sh" "$ORIGINAL_BOOT" || fail "Native boot backup mismatch"
CFG_HASH="$("$BB" cat "$PM/backup/appcfg.sha256" 2>/dev/null)"
hash_is "$PM/backup/appcfg" "$CFG_HASH" || fail "Native config backup mismatch"
"$BB" grep -Eq '^command: (HgrmMediaPlayerApp|/system/vendor/sony/bin/HgrmMediaPlayerApp)$' "$PM/backup/appcfg" || fail "Invalid native config"
INSTALLED_HASH="$("$BB" cat "$PM/installed-config.sha256" 2>/dev/null)"
{ hash_is "$CFG" "$INSTALLED_HASH" || hash_is "$CFG" "$CFG_HASH"; } || fail "Player config changed externally"
{ known_wrapper "$BIN/hagodaemon" || hash_is "$BIN/hagodaemon" "$ORIGINAL_HAGO"; } || fail "Audio dispatcher changed externally"
{ hash_is "$BOOT" "$BOOT_SHA" || hash_is "$BOOT" "$ORIGINAL_BOOT"; } || fail "Boot script changed externally"
# r42: Walkman One's boot splash comes back wherever Patchman wrote (or began to write) its own
# ($PM/backup/logo-p12.made exists) and the partition is not Walkman One's, from the backup, which must
# be Walkman One's (else Remove stops here, before changing anything; a Walkman One reflash restores it).
LOGO_DEV=/dev/block/mmcblk0p12
LOGO_W1=069dd51080d5dc16b3f764710953c1709fc1600190766a3b882df5091e88076e
logo_sha() { "$BB" dd if="$LOGO_DEV" bs=4096 count=768 2>/dev/null | "$BB" sha256sum | "$BB" cut -d' ' -f1; }
LOGO_RESTORE=0
if [ -f "$PM/backup/logo-p12.made" ] && [ "$(logo_sha)" != "$LOGO_W1" ]; then
    hash_is "$PM/backup/logo-p12" "$LOGO_W1" || fail "Boot splash backup missing or changed"
    LOGO_RESTORE=1
fi
progress 20
require_space /system 1024
require_space /data 64
if [ "$LOGO_RESTORE" = 1 ]; then
    "$BB" dd if="$PM/backup/logo-p12" of="$LOGO_DEV" bs=4096 conv=notrunc 2>/dev/null
    sync
    if [ "$(logo_sha)" != "$LOGO_W1" ]; then
        "$BB" dd if="$PM/backup/logo-p12" of="$LOGO_DEV" bs=4096 conv=notrunc 2>/dev/null
        sync
        [ "$(logo_sha)" = "$LOGO_W1" ] || fail "Boot splash not restored (backup kept in $PM/backup/logo-p12)"
    fi
    echo "state: Walkman One's boot splash restored"
fi
if [ "$(logo_sha)" = "$LOGO_W1" ]; then "$BB" rm -f "$PM/backup/logo-p12" "$PM/backup/logo-p12.made"; fi
put "$PM/backup/appcfg" "$CFG" 644 || fail "Restore native config"
progress 45
put "$PM/backup/hagodaemon" "$BIN/hagodaemon" 755 0:2000 || fail "Restore native daemon"
progress 70
put "$PM/backup/bootswitcher.sh" "$BOOT" 755 || fail "Restore native boot"
progress 95
# r36: Sony's daemon preloads nothing; DSEE Ultimate's preload file goes too (its engine files stay, inert).
if known_dsee "$ROOT/preload/SoundServiceFw.so"; then "$BB" rm -f "$ROOT/preload/SoundServiceFw.so"; fi
if known_usbawake "$ROOT/preload/UsbMgrServiceFw.so"; then "$BB" rm -f "$ROOT/preload/UsbMgrServiceFw.so"; fi
# r43: the card emulator's NfcService preload goes too (the card files in /contents/NFC are the owner's).
if known_nfcemu "$ROOT/preload/NfcService.so"; then "$BB" rm -f "$ROOT/preload/NfcService.so"; fi
# r41: Sony's screen table as it was, only when it is Patchman's edit of Sony's own table.
SCREENS=$BIN/ScreenSettings.json
if hash_is "$SCREENS" 2e5d73b290741298d287f8baba481716db794639c4a066f8ecf170fb5525574d &&
   hash_is "$SCREENS.pm-orig" c090631ef9e333dfbab65717969316804380cb01253ec36b9bc0566249c4cc57; then
    "$BB" mv -f "$SCREENS.pm-orig" "$SCREENS" || echo "WARN: Sony's screen table not restored"
fi
"$BB" rm -f "$STATE/runtime/cinder_hpeq" "$STATE/armed" "$STATE/pending" "$STATE/confirmed"
: > "$STATE/off"
echo "Patchman removed; native Walkman One active" > "$STATE/status"
# r14: the Wi-Fi daemon loses its setuid bit; with Sony's launcher back nothing starts it.
"$BB" chmod 755 "$PM/wifid" 2>/dev/null
# r41: so does llusbdac's loader (it loads a kernel module); nothing starts it either.
"$BB" chmod 755 "$PM/llusbdac" 2>/dev/null
# r42: and pmboost (it reads the touch panel).
"$BB" chmod 755 "$PM/pmboost" 2>/dev/null
# r19: the YouTube sign-in (the owner's cookies) and the players prepared for it are removed;
# r24: so are YouTube Music's Recently played, Favorites and search history.
"$BB" rm -rf "$STATE/runtime/youtube-session" "$STATE/runtime/youtube-session.tmp" "$STATE/runtime/yt-player" "$STATE/runtime/ytm-library.json" "$STATE/runtime/ytm-library.json.tmp"
# r42: the YouTube Home kept for a fast first open (the account's recommendations) and the queue's
# songs kept on the internal storage go too; so do the battery gauge's learned values and its
# debug history. Keyboard and Home tile choices stay, as preferences do.
"$BB" rm -f "$STATE/runtime/net-home.json" "$STATE/runtime/net-home.json.tmp" "$STATE/runtime/battery-learn.json" "$STATE/runtime"/battery-history-*.csv
"$BB" rm -rf /contents/.nextman-cache
# r44: the kernel settings end with Sony's bootswitcher.sh (it does not run the guard); their status goes.
"$BB" rm -f "$PM/kernel-tune.sh" "$STATE/runtime/kernel-tune.txt"
"$BB" rm -f "$PM/version.txt"
sync
echo "SUCCESS: Patchman removed; Walkman One, music, profiles and cassette preference preserved"
progress 100
pb_wait
