#!/usr/bin/env python3
"""roam-sim.py SCENARIO WIFID — r43: wifid's roaming against a simulated wpa_supplicant.

Run by run-roam-sim.sh inside a Linux container (Docker), never on the player. WIFID is wifid.c built
for the container (x86-64) with its folders moved under /tmp (DIR_, DATA, CONTENTS); /sys/class/net is
a bind-mounted folder holding a wlan0, so wifid takes the radio for on. This script answers on
wpa_supplicant's control socket (/tmp/patchman-wifi/run/ctrl/wlan0) as wpa_supplicant 2.12 does for
the commands wifid sends, with a few access points whose signals the scenario sets, plays the driver
(RECONNECT joins the pinned BSSID, or the strongest when none is pinned, a second later), and checks
what wifid asked for, what it logged and what it wrote to wifi.json. The names and addresses are made
up; the log must name none of them.

Scenarios (each runs in its own container, in parallel):
  move        weak link (-80 dBm), a joinable access point 14 dB stronger: moved over, pin removed once
              joined, the address renewal seen; the page shows the last link meanwhile ("switching")
  blackhole   moved, but no renewal over the new access point in 30 s: back to the one before, and the
              one that failed is not chosen again
  notjoined   the stronger access point cannot be joined: after 20 s the pin goes and the driver
              chooses again; the access point is not chosen again
  strong      a good link (-60 dBm): no roaming scans at all
  backoff     weak, nothing better: scans 30 s, then 60 s apart
  bt5g        Bluetooth is the output and the link is on 5 GHz: only a 5 GHz access point is taken
  stall       r45: wpa_supplicant gave up at start (DISCONNECTED, no scan, no event): REASSOCIATE about
              15 s later, joined, and asked no more (the other scenarios never send it)
  away        r48: no saved network in range: wpa_supplicant's scans slowed (5 s, then 10, 20 s with the
              screen on), paused with the screen off, 10 s and a scan 3 s after it comes on, not paused
              while the network player plays or downloads wait, and 5 s again once joined. wifid is
              built with its search 5x faster here (SEEK_FAST_S 8, SEEK_GROW 1)
"""
import json
import os
import socket
import subprocess
import sys
import time

RUN = "/tmp/patchman-wifi/run"
CTRL_DIR = RUN + "/ctrl"
CTRL = CTRL_DIR + "/wlan0"
UI = "/tmp/patchman-wifi/ui"
SSID = "Home Net"
BACKLIGHT = "/tmp/simbacklight"     # (wifid built with these paths: run-roam-sim.sh)
NETSTATE = "/tmp/simnetstate.json"


class AP:
    def __init__(self, bssid, freq, sig, flags="[WPA2-PSK+SAE-CCMP][ESS]", ssid=SSID, joinable=True, age=0):
        self.bssid, self.freq, self.sig, self.flags, self.ssid, self.joinable = bssid, freq, sig, flags, ssid, joinable
        self.age = age      # s since it was last heard (BSS age): over 0, an entry left from an earlier scan


class Fake:
    """wpa_supplicant's control interface, as much of it as wifid uses."""

    def __init__(self, aps, cur):
        self.aps = {a.bssid: a for a in aps}
        self.cur, self.state, self.pin = cur, "COMPLETED", None
        self.disconnected, self.connect_at = False, None
        # r48: while SCANNING, its own scans every scan_interval + 2 s (the scan's time), joining a
        # joinable access point of the network once one is heard; SCAN starts one at once
        self.interval, self.next_scan, self.scans = 5, None, []
        self.log = []            # (time, command) in the order received
        self.attached = set()
        self.t0 = time.monotonic()
        os.makedirs(CTRL_DIR, exist_ok=True)
        try:
            os.unlink(CTRL)
        except FileNotFoundError:
            pass
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
        self.sock.bind(CTRL)
        self.sock.settimeout(0.05)

    def t(self):
        return time.monotonic() - self.t0

    def event(self, text):
        for a in list(self.attached):
            try:
                self.sock.sendto(text.encode(), a)
            except OSError:
                self.attached.discard(a)

    def status(self):
        s = ""
        if self.state == "COMPLETED":
            ap = self.aps[self.cur]
            s += "bssid=%s\nfreq=%d\nssid=%s\nid=0\nmode=station\npairwise_cipher=CCMP\ngroup_cipher=CCMP\n" \
                 "key_mgmt=WPA2-PSK\n" % (ap.bssid, ap.freq, ap.ssid)
        return s + "wpa_state=%s\nip_address=192.168.1.50\naddress=02:11:22:33:44:55\n" % self.state

    def scan_results(self):
        r = "bssid / frequency / signal level / flags / ssid\n"
        for a in self.aps.values():
            r += "%s\t%d\t%d\t%s\t%s\n" % (a.bssid, a.freq, a.sig, a.flags, a.ssid)
        return r

    def handle(self, cmd, addr):
        self.log.append((self.t(), cmd))
        w = cmd.split()
        if cmd == "PING":
            return "PONG\n"
        if cmd == "STATUS":
            return self.status()
        if cmd == "SIGNAL_POLL":
            if self.state != "COMPLETED":
                return "FAIL\n"
            ap = self.aps[self.cur]
            return "RSSI=%d\nLINKSPEED=65\nNOISE=9999\nFREQUENCY=%d\n" % (ap.sig, ap.freq)
        if cmd == "SCAN":
            if self.state == "SCANNING":
                self.next_scan = time.monotonic() + 2.0
            return "OK\n"
        if w[0] == "SCAN_INTERVAL" and len(w) == 2:
            self.interval = int(w[1])      # (for the next wait, as wpa_supplicant)
            return "OK\n"
        if cmd == "SCAN_RESULTS":
            return self.scan_results()
        if w[0] == "BSS" and len(w) == 2:
            a = self.aps.get(w[1].lower())
            return "id=1\nbssid=%s\nfreq=%d\nbeacon_int=100\ncapabilities=0x0411\nqual=0\nnoise=-92\nlevel=%d\n" \
                   "tsf=0000000000000000\nage=%d\nie=%s\nflags=%s\nssid=%s\n" % (a.bssid, a.freq, a.sig, a.age, "dd" * 300,
                                                                            a.flags, a.ssid) if a else ""
        if w[:3] == ["SET_NETWORK", "0", "bssid"] and len(w) == 4:
            self.pin = None if w[3] == "any" else w[3].lower()
            return "OK\n"
        if cmd in ("ENABLE_NETWORK 0", "ENABLE_NETWORK all", "RECONFIGURE"):
            if cmd == "RECONFIGURE":
                self.pin = None
            return "OK\n"
        if cmd == "DISCONNECT":
            if self.state == "COMPLETED":
                self.event("<3>CTRL-EVENT-DISCONNECTED bssid=%s reason=3 locally_generated=1" % self.cur)
            self.state, self.cur, self.disconnected, self.connect_at = "DISCONNECTED", None, True, None
            return "OK\n"
        if cmd in ("RECONNECT", "REASSOCIATE"):
            if self.disconnected or cmd == "REASSOCIATE":
                self.disconnected, self.state, self.connect_at = False, "ASSOCIATING", time.monotonic() + 1.0
            return "OK\n"
        if cmd == "LIST_NETWORKS":
            return "network id / ssid / bssid / flags\n0\t%s\tany\t[CURRENT]\n" % SSID
        if cmd.startswith("GET_CAPABILITY"):
            return "NONE IEEE8021X WPA-EAP WPA-PSK\n"
        if cmd == "ATTACH":
            self.attached.add(addr)
            return "OK\n"
        if cmd == "DETACH":
            self.attached.discard(addr)
            return "OK\n"
        return "UNKNOWN COMMAND\n"

    def step(self):
        if self.state == "SCANNING":
            mono = time.monotonic()
            if self.next_scan is None:
                self.next_scan = mono + 2.0
            elif mono >= self.next_scan:
                self.scans.append(self.t())
                if any(a.ssid == SSID and a.joinable for a in self.aps.values()):
                    self.state, self.next_scan, self.connect_at = "ASSOCIATING", None, mono + 1.0
                else:
                    self.next_scan = mono + self.interval + 2.0
        if self.connect_at and time.monotonic() >= self.connect_at:
            if self.pin:
                target = self.pin if self.pin in self.aps else None
            else:   # the driver: the strongest joinable access point of the name
                c = [a for a in self.aps.values() if a.ssid == SSID and a.joinable]
                target = max(c, key=lambda a: a.sig).bssid if c else None
            if target and self.aps[target].joinable:
                self.state, self.cur, self.connect_at = "COMPLETED", target, None
                self.event("<3>CTRL-EVENT-CONNECTED - Connection to %s completed [id=0 id_str=]" % target)
            else:
                self.connect_at = time.monotonic() + 1.0    # (wpa_supplicant keeps trying)

    def serve(self):
        try:
            data, addr = self.sock.recvfrom(4096)
        except socket.timeout:
            data = None
        if data is not None:
            reply = self.handle(data.decode(errors="replace").strip(), addr)
            if addr:
                try:
                    self.sock.sendto(reply.encode(), addr)
                except OSError:
                    pass
        self.step()

    def cmds(self, prefix=""):
        return [(t, c) for t, c in self.log if c.startswith(prefix)]


fails = []


def check(what, ok):
    print("%s - %s" % ("ok" if ok else "not ok", what))
    if not ok:
        fails.append(what)


def first(log, cmd, after=0.0):
    for t, c in log:
        if t >= after and c == cmd:
            return t
    return None


def run(scenario, wifid):
    for d in ("/tmp/simwifi", "/tmp/simdata", "/tmp/simcontents"):
        os.makedirs(d, exist_ok=True)
    open("/tmp/simwifi/wlan_mt.ko", "w").write("dummy\n")
    open("/tmp/simcontents/Nextman-debug", "w").close()           # debug mode: every roam line logged
    open("/tmp/simdata/enabled", "w").write("1\n")
    with open("/tmp/simdata/wpa.conf", "w") as f:
        f.write("ctrl_interface=%s\nupdate_config=0\nnetwork={\n ssid=%s\n key_mgmt=WPA-PSK\n psk=\"x2345678\"\n}\n"
                % (CTRL_DIR, SSID.encode().hex()))

    A1 = "02:00:00:00:00:01"
    A2 = "02:00:00:00:00:02"
    A3 = "02:00:00:00:00:03"
    others = [AP("02:00:00:00:00:04", 5180, -50, "[WPA2-SAE-CCMP][SAE-H2E][ESS]", joinable=False),   # WPA3 only
              AP("02:00:00:00:00:05", 2422, -40, "[WPA2-PSK-CCMP][ESS]", ssid="Neighbour")]
    if scenario == "move":      # (and an entry left in wpa_supplicant's table from an earlier scan: not taken)
        fake = Fake([AP(A1, 2412, -80), AP(A2, 2437, -66), AP("02:00:00:00:00:06", 2462, -40, age=45)] + others, A1)
        length = 32
    elif scenario == "blackhole":
        fake = Fake([AP(A1, 2412, -80), AP(A2, 2437, -66)] + others, A1)
        length = 115
    elif scenario == "notjoined":
        fake = Fake([AP(A1, 2412, -80), AP(A2, 2437, -66, joinable=False)] + others, A1)
        length = 110
    elif scenario == "strong":
        fake = Fake([AP(A1, 2412, -60), AP(A2, 2437, -40)] + others, A1)
        length = 40
    elif scenario == "backoff":
        fake = Fake([AP(A1, 2412, -80)] + others, A1)
        length = 105
    elif scenario == "bt5g":
        fake = Fake([AP(A1, 5180, -80), AP(A2, 2437, -55), AP(A3, 5745, -70)] + others, A1)
        length = 30
    elif scenario == "away":    # r48: away from the network (only others in range); it comes back at 51 s
        fake = Fake(others, None)
        fake.state = "SCANNING"
        length = 85
    elif scenario == "stall":   # r45: wpa_supplicant 2.12 after the driver's own choice was rejected
        fake = Fake([AP(A1, 2412, -40), AP(A2, 5745, -65)] + others, None)
        fake.state = "DISCONNECTED"
        length = 45
    else:
        sys.exit("unknown scenario " + scenario)

    def screen(on):
        with open(BACKLIGHT, "w") as f:
            f.write("120\n" if on else "0\n")

    def netstate(owner, st, waiting):
        with open(NETSTATE + ".tmp", "w") as f:
            json.dump({"owner": owner, "st": st, "dl": {"got": 0, "len": 0, "n": waiting, "v": "", "wait": ""}}, f,
                      separators=(",", ":"))
        os.rename(NETSTATE + ".tmp", NETSTATE)

    screen(True)
    netstate("sony", "stopped", 0)
    # (the search begins after wifid's start-up scan is read, about 4 s in: 10 s at 12 s, 20 s at 24 s)
    steps = {27: lambda: screen(False),                         # (nothing needs the network: paused)
             33: lambda: screen(True),                          # 10 s, and a scan 3 s later
             43: lambda: (screen(False), netstate("net", "playing", 0)),
             47: lambda: netstate("sony", "stopped", 2),        # downloads wait: still not paused
             51: lambda: fake.aps.update({A1: AP(A1, 2412, -50)})} if scenario == "away" else {}
    logf = open("/tmp/wifid.log", "w")
    p = subprocess.Popen([wifid], stdout=subprocess.DEVNULL, stderr=logf)
    samples = []        # (time, state, switching, wpa) from wifi.json
    renewed_at = None
    bt_sent = False
    last_sample = 0.0
    while fake.t() < length:
        fake.serve()
        now = fake.t()
        for at in [k for k in steps if now >= k]:
            steps.pop(at)()
        if scenario == "bt5g" and not bt_sent and os.path.isdir(UI):
            with open(UI + "/.c.tmp", "w") as f:
                f.write("bluetooth\n1\n")
            os.rename(UI + "/.c.tmp", UI + "/cmd.9")
            bt_sent = True
        if scenario == "move" and renewed_at is None and fake.cur == A2 and fake.state == "COMPLETED":
            renewed_at = now + 2.0
        if renewed_at is not None and renewed_at > 0 and now >= renewed_at:
            with open(RUN + "/dns", "w") as f:     # what dhcp.sh does at a renewal
                f.write("192.168.1.1\n")
            renewed_at = -1
        if now - last_sample >= 0.25:
            last_sample = now
            try:
                j = json.load(open(UI + "/wifi.json"))
                samples.append((now, j["state"], j["switching"], j["wpa"]))
            except (OSError, ValueError):
                pass
    p.terminate()
    p.wait()
    logf.close()
    log = open("/tmp/wifid.log").read()
    roam_lines = [l.split("] ", 1)[1] for l in log.splitlines() if "] roam: " in l]
    print("# wifid's roam lines:")
    for l in roam_lines:
        print("#   " + l)
    print("# commands: " + ", ".join("%.1f %s" % (t, c) for t, c in fake.log
                                     if c.split()[0] not in ("PING", "STATUS", "SIGNAL_POLL", "BSS")))

    check("%s: the log names no network and no access point" % scenario,
          SSID not in log and "02:00:00" not in log and "Neighbour" not in log)
    pins = fake.cmds("SET_NETWORK 0 bssid 02:")
    scans = fake.cmds("SCAN")
    scans = [t for t, c in scans if c == "SCAN"]
    if scenario == "move":
        t_pin = first(fake.log, "SET_NETWORK 0 bssid " + A2)
        t_dis = first(fake.log, "DISCONNECT", t_pin or 0)
        t_rec = first(fake.log, "RECONNECT", t_dis or 0)
        t_any = first(fake.log, "SET_NETWORK 0 bssid any", t_rec or 0)
        t_en = first(fake.log, "ENABLE_NETWORK 0", t_any or 0)
        check("move: pinned the stronger access point, then DISCONNECT, RECONNECT, pin removed, network enabled",
              None not in (t_pin, t_dis, t_rec, t_any, t_en))
        check("move: only that pin", [c for _, c in pins] == ["SET_NETWORK 0 bssid " + A2])
        check("move: on the stronger access point at the end", fake.cur == A2 and fake.state == "COMPLETED" and fake.pin is None)
        check("move: logged the move with numbers only",
              "roam: to a stronger access point of the network (2437 MHz, -66 dBm; here -80 dBm)" in roam_lines)
        check("move: logged the join", any(l.startswith("roam: the stronger access point joined (2437 MHz") for l in roam_lines))
        check("move: saw the renewal", "roam: the address was renewed over the new access point" in roam_lines)
        # (the change takes about a second here, as on the player: often within one of wifid's ticks, so
        # wifi.json may never need "switching"; it must never leave "connected")
        start = next((s[0] for s in samples if s[1] == "connected"), None)
        later = [s for s in samples if start is not None and s[0] >= start]
        check("move: the page showed connected throughout, the change-over included (%d samples)" % len(later),
              start is not None and start < (t_dis or 0) and all(s[1] == "connected" for s in later))
        check("move: connected, not switching, at the end", samples and samples[-1][1] == "connected" and not samples[-1][2])
    elif scenario == "blackhole":
        t_back = first(fake.log, "SET_NETWORK 0 bssid " + A1)
        check("blackhole: pinned the stronger one, then the one before",
              [c for _, c in pins] == ["SET_NETWORK 0 bssid " + A2, "SET_NETWORK 0 bssid " + A1])
        t_join = first(fake.log, "SET_NETWORK 0 bssid any")
        check("blackhole: back about 30 s after joining (%.1f s)" % ((t_back or 0) - (t_join or 0)),
              t_back and t_join and 29 <= t_back - t_join <= 36)
        check("blackhole: logged it", any(l.startswith("roam: the address was not renewed over the new access point in 30 s; back")
                                          for l in roam_lines))
        check("blackhole: logged the way back", any(l.startswith("roam: the access point left before joined") for l in roam_lines))
        check("blackhole: back on the access point before, no pin", fake.cur == A1 and fake.state == "COMPLETED" and fake.pin is None)
        check("blackhole: a later scan does not choose the failed one again",
              len([t for t in scans if t > t_back + 30]) >= 1 and any("nothing 8 dB stronger" in l for l in roam_lines))
    elif scenario == "notjoined":
        t_pin = first(fake.log, "SET_NETWORK 0 bssid " + A2)
        t_any = first(fake.log, "SET_NETWORK 0 bssid any")
        check("notjoined: the pin went about 20 s later (%.1f s)" % ((t_any or 0) - (t_pin or 0)),
              t_pin and t_any and 20 <= t_any - t_pin <= 26)
        check("notjoined: logged it", "roam: not joined in 20 s; the driver chooses again" in roam_lines)
        check("notjoined: the driver's choice joined", fake.cur == A1 and fake.state == "COMPLETED" and fake.pin is None)
        check("notjoined: not pinned again", len(pins) == 1)
        check("notjoined: a later scan found nothing to move to", any("nothing 8 dB stronger" in l for l in roam_lines))
    elif scenario == "strong":
        check("strong: only wifid's start-up scan (%d)" % len(scans), len(scans) == 1)
        check("strong: no pin", not pins and not roam_lines)
    elif scenario == "backoff":
        roam_scans = scans[1:]     # (the first is wifid's start-up scan)
        gaps = [round(b - a, 1) for a, b in zip(roam_scans, roam_scans[1:])]
        check("backoff: roaming scans 30 s then 60 s apart (%s)" % gaps,
              len(roam_scans) == 3 and 29 <= gaps[0] <= 34 and 59 <= gaps[1] <= 64)
        check("backoff: no pin", not pins)
        check("backoff: logged the backoff", any("next look in 30 s" in l for l in roam_lines)
              and any("next look in 60 s" in l for l in roam_lines))
    elif scenario == "bt5g":
        check("bt5g: moved to the 5 GHz access point, not the stronger 2.4 GHz one",
              [c for _, c in pins] == ["SET_NETWORK 0 bssid " + A3] and fake.cur == A3)
    elif scenario == "away":
        iv = [(round(t, 1), int(c.split()[1])) for t, c in fake.log if c.startswith("SCAN_INTERVAL ")]
        print("# SCAN_INTERVAL: %s; its own scans at %s" % (iv, [round(s, 1) for s in fake.scans]))
        before = [v for t, v in iv if t < 27]
        check("away: 5 s for the first 8 s of the search, then 10 and 20 s with the screen on (%s)" % before,
              before == [10, 20] and 11 <= iv[0][0] <= 14 and 23 <= iv[1][0] <= 26)
        paused = [t for t, v in iv if v == 3600]
        check("away: paused within 2 s of the screen going off", len(paused) == 1 and 27 <= paused[0] <= 29)
        back = [(t, v) for t, v in iv if 33 <= t < 43]
        rescans = [t for t, c in fake.log if c == "SCAN" and t >= 33]
        check("away: the screen on: 10 s again at once (%s), a scan 3 s later (%s)" % (back, rescans),
              back and back[0][1] == 10 and back[0][0] <= 35 and rescans and 35.5 <= rescans[0] <= 38.5)
        check("away: not paused while the network player plays or downloads wait",
              all(v <= 300 for t, v in iv if 43 <= t))
        gaps = [round(b - a, 1) for a, b in zip(fake.scans, fake.scans[1:])]
        check("away: its own scans 7 s apart at first, at most the one already due in the pause (%s)" % gaps,
              gaps[:2] == [7.0, 7.0] and len([s for s in fake.scans if paused and paused[0] < s < 36]) <= 1)
        check("away: joined when the network came back, then 5 s again (%s)" % iv[-1:],
              fake.state == "COMPLETED" and fake.cur == A1 and iv and iv[-1][1] == 5)
        check("away: logged the pause and the screen's resume, naming nothing",
              "search: no saved network in range; scans paused" in log and "search: scans again (the screen is on)" in log)
    kicks = [t for t, c in fake.log if c == "REASSOCIATE"]
    if scenario == "stall":
        check("stall: REASSOCIATE once, 15 to 20 s in (%s)" % ["%.1f" % k for k in kicks], len(kicks) == 1 and 15 <= kicks[0] <= 20)
        check("stall: joined", fake.state == "COMPLETED" and fake.cur == A1)
        check("stall: logged it, naming nothing", "join again: wpa_supplicant stopped trying (DISCONNECTED for 1" in log)
        check("stall: the page shows connected at the end", samples and samples[-1][1] == "connected")
    else:
        check("%s: no REASSOCIATE (wpa_supplicant was never left stuck)" % scenario, not kicks and "join again" not in log)
    print("%s - roam-sim %s: %d failed" % ("not ok" if fails else "ok", scenario, len(fails)))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(run(sys.argv[1], sys.argv[2]))
