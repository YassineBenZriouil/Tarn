#!/usr/bin/env python3
"""Measures one command with the kernel's own per-process counters.

measure.py <label> <settle-seconds> <sample-seconds> -- command...
Adds the VideoToolbox decoder process the command causes, if a new one appears.
Memory is phys_footprint (what Activity Monitor shows), CPU is % of one core.
"""
import ctypes, os, subprocess, sys, time
lib = ctypes.CDLL("/usr/lib/libproc.dylib")
class TB(ctypes.Structure): _fields_ = [("n", ctypes.c_uint32), ("d", ctypes.c_uint32)]
tb = TB(); ctypes.CDLL(None).mach_timebase_info(ctypes.byref(tb)); NS = tb.n / tb.d

def usage(pid):
    buf = (ctypes.c_uint64 * 128)()
    if lib.proc_pid_rusage(pid, 6, ctypes.byref(buf)) != 0: return None
    v = buf[2:]  # skip the 16-byte uuid
    return dict(cpu=(v[0] + v[1]) * NS / 1e9, wakes=v[2] + v[3], mem=v[7] / 1048576,
                peak=v[28] / 1048576, energy=v[39] / 1e9)

def decoders():
    out = subprocess.run(["pgrep", "-f", "VTDecoderXPCService"], capture_output=True, text=True).stdout
    return {int(p) for p in out.split()}

def main():
    label, settle, secs = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
    cmd = sys.argv[sys.argv.index("--") + 1:]
    before = decoders()
    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL if os.environ.get("QUIET") else None, stderr=subprocess.DEVNULL)
    try:
        time.sleep(settle)
        pids = {"app": proc.pid}
        new = [p for p in decoders() - before if usage(p)]
        for i, p in enumerate(new): pids[f"decoder{i or ''}"] = p
        a = {k: usage(p) for k, p in pids.items()}; t = time.time()
        mems = {k: [] for k in pids}
        while time.time() - t < secs:
            time.sleep(0.5)
            for k, p in pids.items():
                u = usage(p)
                if u: mems[k].append(u["mem"])
        dt = time.time() - t
        for k, p in pids.items():
            b = usage(p)
            if not a[k] or not b: print(f"{label:24} {k:9} gone"); continue
            print(f"{label:24} {k:9} mem {sum(mems[k])/len(mems[k]):7.1f} MB  max {max(mems[k]):7.1f}  "
                  f"cpu {100*(b['cpu']-a[k]['cpu'])/dt:5.2f}%  wakes/s {(b['wakes']-a[k]['wakes'])/dt:6.1f}  "
                  f"power {1000*(b['energy']-a[k]['energy'])/dt:6.1f} mW", flush=True)
    finally:
        proc.terminate(); proc.wait()
main()
