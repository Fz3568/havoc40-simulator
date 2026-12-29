"""Keeps the processor cool. Work halts when it gets too hot and resumes afterwards. Every long loop calls breathe(): it works in short slices with rests between them, the rests grow as the temperature
climbs, and at HARD degrees everything stops until RESUME.  H40_HOT=1 switches it off, H40_HARD / H40_RESUME / H40_AIM move the limits."""
import ctypes, os, time
from ctypes import wintypes
HARD, RESUME, AIM = (float(os.environ.get(k, v)) for k, v in (('H40_HARD', 62), ('H40_RESUME', 54), ('H40_AIM', 57)))
OFF = bool(os.environ.get('H40_HOT')) or os.name != 'nt'
class _Value(ctypes.Structure): _fields_ = [('status', wintypes.DWORD), ('pad', wintypes.DWORD), ('value', ctypes.c_double)]
_q = None
def _open():
    global _q
    p = ctypes.WinDLL('pdh'); q = ctypes.c_void_p(); cs = []
    if p.PdhOpenQueryW(None, 0, ctypes.byref(q)): raise OSError('no counters')
    for z in ('\\_TZ.TZ00', '\\_SB.ECTZ'):
        c = ctypes.c_void_p()
        if p.PdhAddEnglishCounterW(q, '\\Thermal Zone Information(%s)\\Temperature' % z, 0, ctypes.byref(c)) == 0: cs.append(c)
    if not cs: raise OSError('no thermal zone')
    _q = (p, q, cs)
def temperature():
    """hottest thermal zone in degrees C, or None if the PC does not report one"""
    try:
        if _q is None: _open()
        p, q, cs = _q; p.PdhCollectQueryData(q); best = None
        for c in cs:
            v = _Value()
            if p.PdhGetFormattedCounterValue(c, 0x200, None, ctypes.byref(v)) == 0 and v.value > 200: best = max(best or 0, v.value - 273.15)
        return best
    except OSError: return None
_rest, _t, _seen, peak, paused = 1.5, 0., 0., 0., 0.             # rest: seconds of rest per second of work
def _log(T):
    try:
        from . import paths
        with open(paths.WORK + '/temperature.log', 'a') as f: f.write('%s %.1f C, resting %.0f%%\n' % (time.strftime('%F %T'), T, 100 * _rest / (1 + _rest)))
    except OSError: pass
def breathe(*_):
    global _rest, _t, _seen, peak, paused
    if OFF: return
    now = time.perf_counter()
    if _t == 0.: _t = now
    if now - _t < .06: return
    T = temperature()
    if T is None: time.sleep(.24); _t = time.perf_counter(); return     # no reading: stay on the safe side, one third load
    if T > peak: peak = T
    if T >= 65: _log(T)
    if T >= HARD:
        t0 = time.perf_counter()
        while T is not None and T > RESUME: time.sleep(1.); T = temperature()
        paused += time.perf_counter() - t0; _rest = min(8., max(1.5, _rest * 1.5))
    else:
        if now - _seen > .5: _seen = now; _rest = min(8., max(.5, _rest * (1.12 if T > AIM + 1 else .93 if T < AIM - 1 else 1.)))
        time.sleep(min(1.5, (now - _t) * _rest))
    _t = time.perf_counter()
def status(): return 'peak %.0f C, paused %.0f s, resting %.0f%% of the time' % (peak, paused, 100 * _rest / (1 + _rest))
