"""pmboost's host test (run-tests.sh): touches into a FIFO, the floor read from a plain file."""
import os, signal, struct, subprocess, sys, time

BIN, WORK = sys.argv[1], sys.argv[2]
EV_SYN, EV_KEY, EV_ABS, BTN_TOUCH = 0, 1, 3, 0x14a
failures = []

def check(ok, what):
    print(('ok    ' if ok else 'FAIL  ') + what)
    if not ok: failures.append(what)

def ev(t, c, v): return struct.pack('<IIHHi', 0, 0, t, c, v)
def report(x, y, touching=True):
    # the himax panel's protocol A report (pmswipe's README), or its lift
    if not touching:
        return ev(EV_ABS, 0x18, 0) + ev(EV_KEY, BTN_TOUCH, 0) + ev(EV_SYN, 0, 0)
    return (ev(EV_ABS, 0x35, 2 * x) + ev(EV_ABS, 0x36, 2 * y) + ev(EV_ABS, 0x30, 40) + ev(EV_ABS, 0x18, 1)
            + ev(EV_SYN, 2, 0) + ev(EV_KEY, BTN_TOUCH, 1) + ev(EV_SYN, 0, 0))

class Run:
    def __init__(self, floor, top=1300000, bottom=598000):
        self.fifo = os.path.join(WORK, 'event1')
        if os.path.exists(self.fifo): os.unlink(self.fifo)
        os.mkfifo(self.fifo)
        self.min = os.path.join(WORK, 'scaling_min_freq')
        open(self.min, 'w').write('%d\n' % floor)
        open(os.path.join(WORK, 'max'), 'w').write('%d\n' % top)
        open(os.path.join(WORK, 'min'), 'w').write('%d\n' % bottom)
        self.p = subprocess.Popen([BIN, self.fifo, self.min, os.path.join(WORK, 'max'), os.path.join(WORK, 'min')],
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.w = os.open(self.fifo, os.O_WRONLY)   # (opens once pmboost has the FIFO open)
        time.sleep(0.15)
    def send(self, data): os.write(self.w, data)
    def floor(self): return int(open(self.min).read().strip() or 0)
    def stop(self, sig=signal.SIGTERM):
        self.p.send_signal(sig)
        out = self.p.communicate(timeout=3)[0].decode()
        os.close(self.w)
        return out

# a touch: up at once, held while the finger moves and 1 s after it lifts, then back
r = Run(598000)
check(r.floor() == 598000, 'nothing touched: the floor as it was')
r.send(report(100, 200))
time.sleep(0.05)
check(r.floor() == 1300000, 'the first touch report: the floor at the top within 50 ms')
for i in range(8):
    time.sleep(0.15)
    r.send(report(100, 200 + 20 * i))
check(r.floor() == 1300000, 'while the finger moves: still at the top (1.2 s)')
r.send(report(0, 0, touching=False))
time.sleep(0.7)
check(r.floor() == 1300000, 'lifted 0.7 s ago: still at the top')
time.sleep(0.5)
check(r.floor() == 598000, 'lifted 1.2 s ago: back at the bottom')
time.sleep(0.3)
check(r.floor() == 598000, 'and stays (no touches, nothing written)')
# a finger resting: 0.5 s after its last report
r.send(report(10, 10))
time.sleep(0.3)
check(r.floor() == 1300000, 'a finger down: at the top')
time.sleep(0.4)
check(r.floor() == 598000, 'resting without reports for 0.7 s: back down')
# stopped while up: back down
r.send(report(10, 20))
time.sleep(0.05)
out = r.stop()
check(r.floor() == 598000, 'stopped (SIGTERM) at the top: back down')
check('touches raise the floor to 1300000' in out, 'says what it does: ' + out.strip().splitlines()[0] if out.strip() else 'no output')

# someone else's floor (747.5 MHz): raised, then back to theirs
r = Run(747500)
r.send(report(5, 5))
time.sleep(0.05)
check(r.floor() == 1300000, "another floor: raised too")
r.send(report(0, 0, touching=False))
time.sleep(1.2)
check(r.floor() == 747500, "and back to that floor, not the bottom")
r.stop()

# a floor left at the top by a pmboost stopped hard: down at start
r = Run(1300000)
check(r.floor() == 598000, 'a top floor at start (a killed pmboost): back to the bottom')
r.stop()

print('PASS' if not failures else 'FAILED')
sys.exit(1 if failures else 0)
