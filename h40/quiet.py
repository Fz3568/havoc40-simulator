"""Keeps the simulator out of the way of whatever else the PC is doing: idle priority, efficiency cores only (if the processor has
them), temporary files and caches on the work drive. Runs in every simulator process, workers included.  H40_LOUD=1 turns it off."""
import ctypes, os, struct, sys, tempfile
def efficiency_cores():
    try:
        f = ctypes.WinDLL('kernel32').GetSystemCpuSetInformation; f.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong), ctypes.c_void_p, ctypes.c_ulong]
        n = ctypes.c_ulong(0); f(None, 0, ctypes.byref(n), None, 0); b = ctypes.create_string_buffer(n.value)
        if not f(b, n.value, ctypes.byref(n), None, 0): return []
        o = 0; by = {}
        while o < n.value:
            size, _ = struct.unpack_from('<II', b, o); lp, eff = struct.unpack_from('<IHBBBBB', b, o + 8)[2::4]; by.setdefault(eff, []).append(lp); o += size
        return by[min(by)] if len(by) > 1 else []
    except Exception: return []
CORES = efficiency_cores()
def apply():
    from . import paths
    os.makedirs(paths.TMP, exist_ok=True); os.environ['TEMP'] = os.environ['TMP'] = paths.TMP; tempfile.tempdir = paths.TMP; sys.pycache_prefix = paths.WORK + '/pycache'
    if os.name != 'nt' or os.environ.get('H40_LOUD'): return
    k = ctypes.WinDLL('kernel32'); k.GetCurrentProcess.restype = ctypes.c_void_p; me = ctypes.c_void_p(k.GetCurrentProcess())
    k.SetPriorityClass(me, 0x40)                          # IDLE_PRIORITY_CLASS: runs only when nothing else wants the core
    if CORES: k.SetProcessAffinityMask(me, ctypes.c_size_t(sum(1 << c for c in CORES)))
