.pragma library
// Nextman r45 (owner's request): the cassette screen's tapes, reels and formats, as Wampy has them
// (github.com/unknown321/wampy: src/cassette/cassette.cpp Config::GetDefault and the codec switch,
// cassette/*/config.txt for where each tape's text and reels go; images/cassette-to-format.png).
// The images are Wampy's, decoded by tools/cassette-art.py: v1.5.1's assets/tape.png is the UCX tape
// and assets/reels.png the standard reels; the others are tape-NAME.png and reels-NAME.png beside them.

// Each tape: its image, where the title and artist go on its label (Wampy's titlex/titley,
// artistx/artisty; no artist on Metal Master), the label's width, and the reels' corner
var TAPES = [
    { key: "ahf", name: "AHF", file: "tape-ahf.png", title: [83, 112], artist: [83, 77], width: 600, reels: [134, 160] },
    { key: "bhf", name: "BHF", file: "tape-bhf.png", title: [83, 112], artist: [83, 77], width: 600, reels: [134, 160] },
    { key: "chf", name: "CHF", file: "tape-chf.png", title: [83, 112], artist: [83, 77], width: 600, reels: [134, 160] },
    { key: "duad", name: "DUAD", file: "tape-duad.png", title: [83, 112], artist: [83, 77], width: 600, reels: [134, 160] },
    { key: "jhf", name: "JHF", file: "tape-jhf.png", title: [83, 112], artist: [83, 77], width: 600, reels: [134, 160] },
    { key: "metal", name: "METALLIC", file: "tape-metal.png", title: [121, 45], artist: [121, 81], width: 600, reels: [134, 160] },
    { key: "metal_master", name: "Metal Master", file: "tape-metal_master.png", title: [72, 73], artist: null, width: 408, reels: [134.6, 160] },
    { key: "ucx", name: "UCX", file: "tape.png", title: [87, 78], artist: [87, 110], width: 600, reels: [134, 160] },
    { key: "ucx_s", name: "UCX-S", file: "tape-ucx_s.png", title: [87, 78], artist: [87, 110], width: 600, reels: [134, 160] }
]

// The reels: 57 frames, 264 x 58 in 268 x 62 cells, 4 to a row (drawn twice that size)
var REELS = [
    { key: "other", name: "Standard", file: "reels.png" },
    { key: "chf", name: "CHF", file: "reels-chf.png" },
    { key: "metal_master", name: "Metal Master", file: "reels-metal_master.png" }
]

// The formats, in Wampy's order, with Wampy's tape and reels for each
var FORMATS = [
    { key: "mp3_128", label: "MP3 / AAC 128 kbps", tape: "chf", reel: "chf" },
    { key: "mp3_160", label: "MP3 / AAC 160 kbps", tape: "bhf", reel: "other" },
    { key: "mp3_256", label: "MP3 / AAC 256 kbps", tape: "ahf", reel: "other" },
    { key: "mp3_320", label: "MP3 / AAC 320 kbps", tape: "jhf", reel: "other" },
    { key: "flac", label: "FLAC / ALAC / APE", tape: "ucx", reel: "other" },
    { key: "aiff", label: "AIFF", tape: "ucx_s", reel: "other" },
    { key: "pcm", label: "WAV", tape: "duad", reel: "other" },
    { key: "hires", label: "Hi-Res", tape: "metal", reel: "other" },
    { key: "dsd", label: "DSD", tape: "metal_master", reel: "metal_master" }
]

// Before any song's format is known: v1.5.1's own cassette (UCX, standard reels)
var FIRST = "flac"

function find(list, key) {
    for (var i = 0; i < list.length; i++) if (list[i].key === key) return list[i]
    return null
}
function tape(key) { return find(TAPES, key) || find(TAPES, "ucx") }
function reel(key) { return find(REELS, key) || find(REELS, "other") }
function format(key) { return find(FORMATS, key) || find(FORMATS, FIRST) }
function defaults() {
    var d = {}
    for (var i = 0; i < FORMATS.length; i++) d[FORMATS[i].key] = { tape: FORMATS[i].tape, reel: FORMATS[i].reel }
    return d
}

// The format of a song, from the text Sony's player shows for it (meta_data's sound_quality_string,
// "FLAC 96kHz/24bit", "MP3 320kbps", "DSD 11.2MHz/1bit") or the network player's (state.json's fmt,
// "FLAC 48 kHz / 24 bit", "AAC 256 kbps"); "" when there is no format to go by. As Wampy: lossy
// songs by bit rate (to 128, 160, 256 kbps, then 320); FLAC, ALAC, APE, AIFF and WAV above 44.1 kHz
// and 16 bit are Hi-Res. Unlike Wampy's code (its table does it), AIFF at CD quality is AIFF, not
// Hi-Res. A lossy song without a bit rate, or a format Wampy does not know, is 320 kbps, as Wampy's
// default.
function classify(text) {
    var s = String(text || "").toUpperCase()
    var m = /^\s*([A-Z][A-Z0-9+\-]*)/.exec(s)
    if (!m) return ""
    var codec = m[1]
    var k = /([0-9.]+)\s*KBPS/.exec(s)
    var kbps = k ? parseFloat(k[1]) : 0
    var r = /([0-9.]+)\s*(KHZ|MHZ)/.exec(s)
    var hz = r ? Math.round(parseFloat(r[1]) * (r[2] === "MHZ" ? 1000000 : 1000)) : 0
    var b = /([0-9]+)\s*BIT/.exec(s)
    var bits = b ? parseInt(b[1], 10) : 0
    var hiRes = hz > 44100 && bits > 16
    if (/^(DSD|DSF|DFF)/.test(codec)) return "dsd"
    if (/^(FLAC|ALAC|APE|MQA)/.test(codec)) return hiRes ? "hires" : "flac"
    if (/^AIF/.test(codec)) return hiRes ? "hires" : "aiff"
    if (/^(WAV|PCM|LPCM)/.test(codec)) return hiRes ? "hires" : "pcm"
    if (kbps <= 0) return "mp3_320"
    if (kbps < 129) return "mp3_128"
    if (kbps < 161) return "mp3_160"
    if (kbps < 257) return "mp3_256"
    return "mp3_320"
}

// cassette-skins.txt: a line per format, "FORMAT TAPE REELS"; a format missing or naming a tape or
// reels that do not exist keeps Wampy's
function parse(text) {
    var d = defaults()
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
        var w = lines[i].replace(/^\s+|\s+$/g, "").split(/\s+/)
        if (w.length < 3 || !d[w[0]]) continue
        if (find(TAPES, w[1])) d[w[0]].tape = w[1]
        if (find(REELS, w[2])) d[w[0]].reel = w[2]
    }
    return d
}
function write(skins) {
    var out = ""
    for (var i = 0; i < FORMATS.length; i++) {
        var f = FORMATS[i].key
        var s = skins[f] || { tape: FORMATS[i].tape, reel: FORMATS[i].reel }
        out += f + " " + s.tape + " " + s.reel + "\n"
    }
    return out
}
