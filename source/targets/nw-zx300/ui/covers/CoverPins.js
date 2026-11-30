.pragma library
// Cover cache store shared by every library screen's CoverCache.qml

var limit = 32          // recent covers kept, all screens together
var maxSide = 100       // px, list thumbnails only (never the 400 px jacket)
var topLimit = 16       // covers kept for one list top
var topScreens = 4      // screens whose top is kept
var entries = []        // recent covers {key, pin}, oldest first
var byKey = ({})
var fronts = []         // live CoverCache fronts, oldest top shown first
var spare = []          // released hidden Images, for reuse
var clock = 0
var off = false         // /data/sony-peq/runtime/cover-cache-off (read once)
var flagClaimed = false

function live(pin) {
    return !!pin && pin.pmLive === true      // a deleted Image reads undefined
}

function liveFront(front) {
    return !!front && front.pmFront === true
}

function keepable(url, w, h) {
    return !off && !!url && w > 0 && h > 0 && w <= maxSide && h <= maxSide
}

// true for the first caller only (that front reads the off switch)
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

// hidden Image for a cover: a released one, or a new one from front
function take(front) {
    while (spare.length) {
        var pin = spare.pop()
        if (live(pin)) return pin
    }
    return front.newPin()
}

function letGo(pin) {
    if (!live(pin)) return
    pin.release()               // cover goes to Qt's pool
    spare.push(pin)
}

// release every cover and delete the hidden Images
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

// recent covers kept
function count() {
    var n = 0
    for (var i = 0; i < entries.length; i++)
        if (live(entries[i].pin)) n++
    return n
}

// covers kept for front's list top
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

// no longer recent (a list top keeps it now)
function unpin(key) {
    var e = byKey[key]
    if (e === undefined) return
    var i = entries.indexOf(e)
    if (i >= 0) entries.splice(i, 1)
    delete byKey[key]
    letGo(e.pin)
}

// keep a cover lower in a list as recent, true when newly kept
function pin(front, url, w, h) {
    if (!keepable(url, w, h)) return false
    var key = w + "x" + h + " " + url
    var e = byKey[key]
    if (e !== undefined) {
        var i = entries.indexOf(e)
        if (live(e.pin)) {
            if (i < entries.length - 1) {          // now the most recent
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

// keep a cover at front's list top, true when newly kept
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
    if (same !== null) {                        // kept already, maybe at another place
        if (at !== null && at !== same) {
            pin(front, at.url, at.w, at.h)
            tops.splice(tops.indexOf(at), 1)
            letGo(at.pin)
        }
        same.slot = slot
    } else {
        fresh = byKey[key] === undefined
        if (at === null && tops.length >= topLimit) {   // oldest place goes
            at = tops[0]
            for (i = 1; i < tops.length; i++)
                if (tops[i].stamp < at.stamp) at = tops[i]
        }
        if (at !== null) {
            pin(front, at.url, at.w, at.h)      // still held by at.pin, recent now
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

// front showed its top, the oldest past topScreens is released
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
