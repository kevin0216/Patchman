.pragma library
// NW-ZX300 port r41: the cover cache's store, one for the whole player (every library screen's
// CoverCache.qml imports this file, so they share it).
//
// Sony's list covers (CoverArt, image://coverart/<id>?84?<database counter>, and the All row's
// image://coverart-triple/<id>?54?<counter>) come from the player's cover provider. The provider
// has its own cache of 20 pictures keyed by content id, shared with the player's 400 px jackets:
// on a hit it copies the stored picture and scales it to the row's size; on a miss it reads the
// picture embedded in the music file through the media store and decodes it, up to 400 px. Both
// run on Qt's image reader thread. Sony makes a list's rows again at every visit. Qt 5.3 keeps a
// picture that no Image uses only in its pool of unused pictures: 2 MB, shared with every other
// picture (one 400 px player jacket is 625 KB), and it drops a quarter of the pool every 30 s. So
// entering a list a few minutes later asked the provider for every cover again, and once more
// than 20 other ids (other lists' covers, track changes' jackets) had been through it, each one
// was a file read and a decode again.
//
// The store keeps covers that rows have shown in use: for each one, a hidden Image with the same
// source, sourceSize and fillMode, which is the same entry in Qt's picture cache. A row made for
// that cover again gets it straight from Qt's cache, ready at once, and the provider is not
// asked. Two kinds are kept:
// - The top of a list: the covers of the rows a list makes when it opens at the top, which is
//   where a list opens when it is entered from Home or the Library menu. Each screen keeps its
//   own, one per place in the list, so the next list shown at that place replaces it (the
//   replaced cover joins the recent covers). Scrolling down a list, or browsing other lists,
//   never pushes them out. Only the `topScreens` screens that showed their top most recently keep
//   theirs; an older screen's top goes to Qt's own pool, as before.
// - The recent covers: the `limit` covers shown most recently anywhere else (lower in a list, or
//   replaced at the top), for going back to a list that opens where it was left. The oldest goes
//   to Qt's own pool.
// Hidden Images that are let go are reused.
//
// Memory: pictures of at most maxSide x maxSide px. Sony's rows are 84 x 84 (27.6 KB decoded, 32
// bits a pixel; the All row's three covers 54 x 54, 11.4 KB). Qt also keeps each picture's
// texture while the picture is cached: a place in its texture atlas, or 27.6 KB if the atlas is
// full. The recent covers: 32 pictures, 0.9 MB of pixels, 1.8 MB at worst. A screen's top: the
// rows a list makes there (its height plus Qt's 320 px cache buffer, about 9-11 rows of 85 px on
// the player, two more covers with the All row), at most topLimit; for 4 screens on the player
// about 48 pictures, 1.3 MB of pixels, 2.6 MB at worst (4 x 16 x 55 KB = 3.5 MB is the bound).
// Plus about 2 KB for each hidden Image.

var limit = 32          // recent covers kept, for every screen together
var maxSide = 100       // px: list thumbnails only, never the player's 400 px jacket
var topLimit = 16       // covers kept for the top of one screen's list
var topScreens = 4      // screens whose top is kept
var entries = []        // recent covers: {key, pin}, least recently shown first
var byKey = ({})
var fronts = []         // live CoverCache fronts, the one that showed its top least recently first
var spare = []          // hidden Images let go, for reuse
var clock = 0
var off = false         // /data/sony-peq/runtime/cover-cache-off (CoverCache.qml reads it once)
var flagClaimed = false

function live(pin) {
    return !!pin && pin.pmLive === true      // (a deleted Image reads undefined)
}

function liveFront(front) {
    return !!front && front.pmFront === true
}

function keepable(url, w, h) {
    return !off && !!url && w > 0 && h > 0 && w <= maxSide && h <= maxSide
}

// True for the first caller only: that front reads the off switch.
function claimFlag() {
    if (flagClaimed) return false
    flagClaimed = true
    return true
}

function setOff(value) {
    off = !!value
    if (off) clear()
}

function addFront(front) {
    if (fronts.indexOf(front) < 0) fronts.unshift(front)
}

function removeFront(front) {
    var i = fronts.indexOf(front)
    if (i >= 0) fronts.splice(i, 1)
}

// A hidden Image to keep a cover with: one let go before, or a new one made by front.
function take(front) {
    while (spare.length) {
        var pin = spare.pop()
        if (live(pin)) return pin
    }
    return front.newPin()
}

function letGo(pin) {
    if (!live(pin)) return
    pin.release()               // its cover goes to Qt's own pool
    spare.push(pin)
}

// Lets every kept cover go (to Qt's own pool) and deletes the hidden Images.
function clear() {
    var i
    for (i = 0; i < entries.length; i++)
        if (live(entries[i].pin)) entries[i].pin.destroy()
    for (i = 0; i < fronts.length; i++) {
        var tops = liveFront(fronts[i]) ? fronts[i].pmTops : []
        for (var k = 0; k < tops.length; k++)
            if (live(tops[k].pin)) tops[k].pin.destroy()
        if (liveFront(fronts[i])) fronts[i].pmTops = []
    }
    for (i = 0; i < spare.length; i++)
        if (live(spare[i])) spare[i].destroy()
    entries = []
    byKey = ({})
    spare = []
}

// Recent covers kept.
function count() {
    var n = 0
    for (var i = 0; i < entries.length; i++)
        if (live(entries[i].pin)) n++
    return n
}

// Covers kept for the top of front's list.
function topCount(front) {
    var tops = liveFront(front) ? front.pmTops : []
    var n = 0
    for (var i = 0; i < tops.length; i++)
        if (live(tops[i].pin)) n++
    return n
}

function has(url, w, h) {
    var e = byKey[w + "x" + h + " " + url]
    return e !== undefined && live(e.pin)
}

function hasTop(front, url, w, h) {
    var key = w + "x" + h + " " + url
    var tops = liveFront(front) ? front.pmTops : []
    for (var i = 0; i < tops.length; i++)
        if (tops[i].key === key && live(tops[i].pin)) return true
    return false
}

// Not a recent cover any more (the top of a list keeps it now).
function unpin(key) {
    var e = byKey[key]
    if (e === undefined) return
    var i = entries.indexOf(e)
    if (i >= 0) entries.splice(i, 1)
    delete byKey[key]
    letGo(e.pin)
}

// A cover a row shows lower in its list, or one the top of a list let go: a recent cover. url as
// the row's Image has it, w x h its sourceSize; the cover must be held (by the row or by the top)
// while this runs, so keeping it asks nothing. front is the CoverCache asking; it makes a hidden
// Image when there is none to reuse. Returns true when the cover is newly kept, false when it was
// kept already or is not kept (off, too large, no url).
function pin(front, url, w, h) {
    if (!keepable(url, w, h)) return false
    var key = w + "x" + h + " " + url
    var e = byKey[key]
    if (e !== undefined) {
        var i = entries.indexOf(e)
        if (live(e.pin)) {
            if (i < entries.length - 1) {          // now the most recently shown
                entries.splice(i, 1)
                entries.push(e)
            }
            return false
        }
        if (i >= 0) entries.splice(i, 1)
        delete byKey[key]
    }
    var holder = null
    while (entries.length >= limit && holder === null) {
        var old = entries.shift()
        delete byKey[old.key]
        if (live(old.pin)) holder = old.pin
    }
    if (holder === null) holder = take(front)
    if (!holder) return false
    holder.hold(url, w, h)
    e = {key: key, pin: holder}
    entries.push(e)
    byKey[key] = e
    return true
}

// A cover a row shows at the top of front's list: slot is the row's place there (px from the
// top of the list), the same at every visit. The cover that was at this place before becomes a
// recent cover. Returns true when the cover is newly kept (it was neither at the top nor recent).
function pinTop(front, slot, url, w, h) {
    if (!keepable(url, w, h) || !liveFront(front)) return false
    var key = w + "x" + h + " " + url
    var tops = []
    var at = null, same = null, i
    for (i = 0; i < front.pmTops.length; i++) {
        var t = front.pmTops[i]
        if (!live(t.pin)) continue
        tops.push(t)
        if (t.slot === slot) at = t
        if (t.key === key) same = t
    }
    var fresh = false
    if (same !== null) {                        // kept already, maybe at another place before
        if (at !== null && at !== same) {
            pin(front, at.url, at.w, at.h)
            tops.splice(tops.indexOf(at), 1)
            letGo(at.pin)
        }
        same.slot = slot
    } else {
        fresh = byKey[key] === undefined
        if (at === null && tops.length >= topLimit) {   // the place shown longest ago goes
            at = tops[0]
            for (i = 1; i < tops.length; i++)
                if (tops[i].stamp < at.stamp) at = tops[i]
        }
        if (at !== null) {
            pin(front, at.url, at.w, at.h)      // still held by at.pin: a recent cover now
            same = at
        } else {
            same = {pin: take(front)}
            if (!same.pin) return false
            tops.push(same)
        }
        same.pin.hold(url, w, h)
        same.slot = slot
        same.key = key
        same.url = url
        same.w = w
        same.h = h
        unpin(key)
    }
    same.stamp = ++clock
    front.pmTops = tops
    shownTop(front)
    return fresh
}

// front showed its top: it is now the most recent screen; the screen that showed its top longest
// ago lets its top go when more than topScreens have one.
function shownTop(front) {
    removeFront(front)
    fronts.push(front)
    var kept = 0, i
    for (i = fronts.length - 1; i >= 0; i--) {
        var f = fronts[i]
        if (!liveFront(f)) {
            fronts.splice(i, 1)
            continue
        }
        if (topCount(f) === 0) continue
        if (++kept > topScreens) dropTops(f)
    }
}

function dropTops(front) {
    var tops = front.pmTops
    for (var i = 0; i < tops.length; i++) letGo(tops[i].pin)
    front.pmTops = []
}
