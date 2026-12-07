"""Design optimization for xschem-tools (docs/integration-map.md, L4; phase 6), driving a PyOPUS optimizer.

    python3 -P -s xt_opt.py <job.json>

PyOPUS comes from PYTHONPATH in IIC-OSIC-TOOLS (/foss/tools/pyopus/...), so this runs with -P -s (no script
folder, no user site) rather than -I, which would drop PYTHONPATH too.

The job (written by tcl/opt.tcl):

    {"decks": [{"corner": "tt", "path": "/abs/tb.tt.spice", "runs": ["tt -40°C", ...]}, ...],
     "variables": [{"name": "wn", "lo": 0.42, "hi": 5, "init": 1, "scale": "lin"}, ...],
     "goals": [{"measure": "tpd_hl", "kind": "min"}, {"measure": "tpd_lh", "kind": "below", "value": 4e-11}, ...],
     "method": "hj", "max_evals": 100, "jobs": 4, "out": "/abs/result.json"}

Each deck is the testbench at one corner, its SIMCMD block a loop over the other conditions (temperatures,
supplies) whose passes start with the line "* xt-opt-params", where each evaluation puts
"alterparam <name> = <value>" lines, and print "xt-run" before their analyses.

ngspice keeps running between evaluations, one process per deck: loading a PDK's models takes seconds (sky130A:
about 13 s) and a candidate a fraction of one. Each deck is split into its netlist (<deck>.base.spice, loaded once
with `ngspice -p`) and its control block, which is sent through stdin for every candidate with the alterparam
lines, followed by "echo xt-done-<n>"; the output up to that line holds the candidate's measurements. A candidate
that doesn't finish in `timeout` seconds (600) or ends ngspice costs 1e6, and the deck gets a fresh ngspice.
The last candidate's output is kept in <deck>.eval.log.

Cost (smaller is better), from the worst case of each goal over every run of every deck:
  min / max      worst / scale, or -worst / scale (scale: |the goal's worst at the start|, else 1)
  target         |worst - value| / |value|, worst being the run furthest from the value
  below / above  constraints: 100 x (how far past the limit) / |limit| when violated, else 0
A run that misses a measurement costs 1e6, so the optimizer leaves that region.

Output: one JSON line per evaluation on stdout ({"eval": n, "cost": c, "best": c_best, "x": {...}}), then
{"done": true, ...}. The result file is rewritten at every improvement (status "running"), so a stopped run
keeps its best point, and at the end (status "done" or "failed"):

    {"status": "done", "evals": n, "method": "hj",
     "initial": {"x": {...}, "cost": c, "worst": {goal key: v}, "met": {goal key: bool}},
     "best": {"x": {...}, "cost": c, "worst": {...}, "met": {...}, "runs": [[label, {measure: v}], ...]},
     "history": [[eval, cost], ...]}

A goal's key is "<measure> <kind>" (e.g. "tpd_lh below").
"""

import json
import math
import os
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

MARKER = "* xt-opt-params"
FAIL = 1e6
_MEAS = re.compile(r"^(\S+)\s+=\s+([-+0-9.eE]+)(\s|$)")


def measures(text):
    """{run index: {name: value}} from ngspice's output: runs counted from the "xt-run" lines."""
    out, run = {}, -1
    for line in text.splitlines():
        if line.strip() == "xt-run":
            run += 1
            out[run] = {}
            continue
        m = _MEAS.match(line)
        if run >= 0 and m:
            try:
                out[run][m.group(1).lower()] = float(m.group(2))
            except ValueError:
                pass
    return out


def key(goal):
    return "%s %s" % (goal["measure"], goal["kind"])


def worst(goal, values):
    kind = goal["kind"]
    if kind in ("min", "below"):
        return max(values)
    if kind in ("max", "above"):
        return min(values)
    return max(values, key=lambda v: abs(v - goal["value"]))      # target


def met(goal, w):
    kind = goal["kind"]
    if kind == "below":
        return w <= goal["value"]
    if kind == "above":
        return w >= goal["value"]
    return None                                                     # objectives are not met or missed


def cost(goals, worsts, scales):
    """The cost of one point from its goals' worst values (None: a measurement is missing)."""
    if any(worsts.get(key(g)) is None for g in goals):
        return FAIL
    c = 0.0
    for g in goals:
        w, k = worsts[key(g)], g["kind"]
        if k == "min":
            c += w / scales[key(g)]
        elif k == "max":
            c -= w / scales[key(g)]
        elif k == "target":
            c += abs(w - g["value"]) / (abs(g["value"]) or 1.0)
        elif k == "below" and w > g["value"]:
            c += 100.0 * (w - g["value"]) / (abs(g["value"]) or 1.0)
        elif k == "above" and w < g["value"]:
            c += 100.0 * (g["value"] - w) / (abs(g["value"]) or 1.0)
    return c


def to_x(v, u):
    """Normalized u (0..1) to the variable's value."""
    u = min(1.0, max(0.0, float(u)))
    if v.get("scale") == "log":
        return v["lo"] * (v["hi"] / v["lo"]) ** u
    return v["lo"] + u * (v["hi"] - v["lo"])


def to_u(v, x):
    if v.get("scale") == "log":
        return math.log(x / v["lo"]) / math.log(v["hi"] / v["lo"])
    return (x - v["lo"]) / (v["hi"] - v["lo"])


class Spice:
    """One ngspice in pipe mode on a deck's netlist; run() sends a control block and returns its output."""

    def __init__(self, path):
        text = open(path).read()
        m = re.search(r"^\.control[ \t]*\n(.*?)^\.endc[ \t]*\n", text, re.S | re.M | re.I)
        if not m:
            raise ValueError("%s has no .control block" % os.path.basename(path))
        self.body = m.group(1)
        if MARKER not in self.body:
            raise ValueError("%s has no '%s' line" % (os.path.basename(path), MARKER))
        self.base = os.path.splitext(path)[0] + ".base.spice"
        with open(self.base, "w") as f:
            f.write(text[:m.start()] + text[m.end():])
        self.dir = os.path.dirname(path)
        self.log = os.path.splitext(path)[0] + ".eval.log"
        self.p = None
        self.n = 0

    def start(self):
        env = dict(os.environ, OMP_NUM_THREADS="1")
        self.p = subprocess.Popen(["ngspice", "-p", os.path.basename(self.base)], cwd=self.dir, env=env,
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  text=True, bufsize=1, errors="replace")
        # a thread reads ngspice's lines into a queue: select() on the pipe would miss lines that readline()
        # has already buffered, and wait for output that never comes
        import queue
        import threading
        self.lines = queue.Queue()

        def pump(stream, q):
            for line in stream:
                q.put(line)
            q.put(None)                                     # ngspice ended
        threading.Thread(target=pump, args=(self.p.stdout, self.lines), daemon=True).start()

    def stop(self):
        if self.p is not None:
            try:
                self.p.stdin.write("quit\n")
                self.p.stdin.flush()
                self.p.wait(5)
            except Exception:
                self.p.kill()
            self.p = None

    def run(self, alter, timeout):
        """The output of one candidate, or None when ngspice didn't finish it (it is then restarted next time)."""
        import queue
        if self.p is None or self.p.poll() is not None:
            self.start()
        self.n += 1
        tag = "xt-done-%d" % self.n
        try:
            self.p.stdin.write(self.body.replace(MARKER, MARKER + "\n" + alter) + "echo %s\n" % tag)
            self.p.stdin.flush()
        except OSError:
            self.p = None
            return None
        out, end = [], time.monotonic() + timeout
        while True:
            try:
                line = self.lines.get(timeout=max(0.01, end - time.monotonic()))
            except queue.Empty:
                line = None
            if line is None:                                # timed out, or ngspice ended
                self.p.kill()
                self.p = None
                out = None
                break
            if line.strip() == tag:
                break
            out.append(line)
        with open(self.log, "w") as f:
            f.write("".join(out) if out is not None else "(no answer: timed out or ngspice ended)\n")
        return None if out is None else "".join(out)


class Job:
    def __init__(self, job):
        self.job = job
        self.decks = job["decks"]
        self.vars = job["variables"]
        self.goals = job["goals"]
        self.scales = None
        self.spice = {d["path"]: Spice(d["path"]) for d in self.decks}
        self.n = 0
        self.best = None
        self.initial = None
        self.history = []
        self.t0 = time.monotonic()

    def run_deck(self, d, xs):
        alter = "\n".join("alterparam %s = %.6g" % (v["name"], x) for v, x in zip(self.vars, xs))
        out = self.spice[d["path"]].run(alter, self.job.get("timeout", 600))
        m = measures(out) if out is not None else {}
        return [(d["runs"][i] if i < len(d["runs"]) else "%s #%d" % (d["corner"], i), m.get(i, {}))
                for i in range(max(len(d["runs"]), len(m)))]

    def evaluate(self, xs):
        with ThreadPoolExecutor(max(1, min(len(self.decks), self.job.get("jobs", 4)))) as pool:
            runs = [r for rs in pool.map(lambda d: self.run_deck(d, xs), self.decks) for r in rs]
        worsts = {}
        for g in self.goals:
            vals = [m.get(g["measure"].lower()) for _, m in runs]
            worsts[key(g)] = None if not vals or any(v is None for v in vals) else worst(g, vals)
        if self.scales is None:                                   # objectives scaled by their start value
            self.scales = {key(g): abs(worsts[key(g)]) if worsts[key(g)] else 1.0 for g in self.goals}
        return runs, worsts

    def point(self, xs, c, worsts, runs=None):
        p = {"x": {v["name"]: x for v, x in zip(self.vars, xs)}, "cost": c,
             "worst": worsts, "met": {key(g): (met(g, worsts[key(g)]) if worsts[key(g)] is not None else False)
                                       for g in self.goals}}
        if runs is not None:
            p["runs"] = runs
        return p

    def __call__(self, u):
        xs = [to_x(v, ui) for v, ui in zip(self.vars, u)]
        runs, worsts = self.evaluate(xs)
        c = cost(self.goals, worsts, self.scales)
        self.n += 1
        self.history.append([self.n, c])
        if self.initial is None:
            self.initial = self.point(xs, c, worsts)
        if self.best is None or c < self.best["cost"]:
            self.best = self.point(xs, c, worsts, runs)
            self.save("running")
        say({"eval": self.n, "cost": c, "best": self.best["cost"], "max": self.job["max_evals"],
                          "x": dict(zip([v["name"] for v in self.vars], xs)),
                          "bestx": self.best["x"]})
        return c

    def close(self):
        for s in self.spice.values():
            s.stop()

    def save(self, status, error=None):
        doc = {"status": status, "evals": self.n, "method": self.job.get("method", "hj"),
               "seconds": round(time.monotonic() - self.t0, 1), "initial": self.initial, "best": self.best,
               "history": self.history, "error": error}
        tmp = self.job["out"] + ".tmp"
        with open(tmp, "w") as f:
            json.dump(doc, f, indent=1)
        os.replace(tmp, self.job["out"])


def optimizer(method, f, n, max_evals):
    import numpy as np
    lo, hi = np.zeros(n), np.ones(n)
    if method == "hj":
        from pyopus.optimizer.hj import HookeJeeves
        return HookeJeeves(f, lo, hi, maxiter=max_evals, step0=0.25, minstep=1e-4)
    if method == "boxcomplex":
        from pyopus.optimizer.boxcomplex import BoxComplex
        return BoxComplex(f, lo, hi, maxiter=max_evals)
    if method == "psade":
        from pyopus.optimizer.psade import ParallelSADE
        return ParallelSADE(f, lo, hi, maxiter=max_evals)
    raise ValueError("method must be hj, boxcomplex or psade, not %s" % method)


class Gone(Exception):
    """xschem closed our stdout: it stopped waiting, so the run ends (the result file has the best so far)."""


def say(obj):
    try:
        print(json.dumps(obj), flush=True)
    except (BrokenPipeError, OSError) as e:
        raise Gone() from e


def main(argv):
    with open(argv[1]) as f:
        spec = json.load(f)
    job = None
    try:
        import numpy as np
        job = Job(spec)
        u0 = np.array([min(1.0, max(0.0, to_u(v, v["init"]))) for v in job.vars])
        opt = optimizer(spec.get("method", "hj"), job, len(job.vars), int(spec["max_evals"]))
        opt.reset(u0)
        opt.run()
        job.save("done")
        job.close()
        say({"done": True, "evals": job.n, "best": job.best["cost"]})
        return 0
    except Gone:
        job.save("stopped")
        job.close()
        return 0
    except Exception as e:                    # the result file says why
        msg = "%s: %s" % (type(e).__name__, e)
        if job is not None:
            job.save("failed", msg)
            job.close()
        else:
            with open(spec["out"], "w") as f:
                json.dump({"status": "failed", "error": msg, "evals": 0}, f)
        try:
            say({"done": True, "error": msg})
        except Gone:
            pass
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
