"""gm/ID lookups for xschem-tools (docs/integration-map.md, L3). One request per run, as JSON in argv[1]; the
answer is JSON on stdout: {"ok": true, ...} or {"ok": false, "error": "..."}. Run as
``python3 -I xt_gmid.py '<json>'``: it imports nothing from the add-on, only pygmid and numpy.

Tables are pygmid techsweep files (.mat) of one reference device per model, swept over L, VGS, VDS and VSB, with
voltages as magnitudes (a PMOS table holds VSG, VSD, VBS). Lengths and widths are in um, currents in A.

Requests (``table`` is the .mat file's path):

  {"op": "info",  "table": T}
      -> L, VGS, VDS, VSB ranges, the reference W, corner and temperature
  {"op": "point", "table": T, "L": 0.5, "VGS": 0.6, "VDS": 0.6, "VSB": 0, "W": 10, "NG": 2, "M": 1}
      -> gm/ID, ID (of all M devices of width W in NG fingers), ID/W, fT, gm/gds, VT, the inversion region
  {"op": "size",  "table": T, "L": 0.5, "GM_ID": 12, "ID": 10e-6, "VDS": 0.6, "VSB": 0, "M": 1}
      -> W of one of the M devices that together carry ID, the fingers (ng) that keep each near the table's W,
         VGS, ID/W, fT, gm/gds

ID/W holds for the table's finger width only (W/ng; checked on IHP sg13_lv_nmos: exact at 5 um per finger, 14%
off at 1 um), so "point" takes W and NG and says how far the finger width is from the table's.
"""

import json
import math
import sys
import warnings

warnings.filterwarnings("ignore")    # scipy's NaN warnings at the table's edges; NaNs are handled below


def region(gm_id):
    """Inversion level from gm/ID (1/V): the usual bounds of the gm/ID method."""
    if gm_id >= 20:
        return "weak"
    if gm_id >= 10:
        return "moderate"
    return "strong"


def scalar(x):
    """A lookup's result as a float (NaN outside the table becomes None)."""
    try:
        v = float(x.flatten()[0]) if hasattr(x, "flatten") else float(x)
    except (TypeError, ValueError, IndexError):
        return None
    return None if math.isnan(v) or math.isinf(v) else v


def check_range(name, value, axis):
    lo, hi = float(min(axis)), float(max(axis))
    if not lo - 1e-9 <= value <= hi + 1e-9:
        raise ValueError("%s = %g is outside the table (%g to %g)" % (name, value, lo, hi))


def load(path):
    from pygmid import Lookup
    return Lookup(path)


def data(t):
    return t._Lookup__DATA


def info(t):
    d = data(t)
    def rng(k):
        import numpy as np
        a = np.atleast_1d(d[k]).astype(float)
        return [float(a.min()), float(a.max()), int(a.size)]
    out = {k: rng(k) for k in ("L", "VGS", "VDS", "VSB")}
    out["W"] = float(__import__("numpy").atleast_1d(d["W"])[0])
    for k in ("CORNER", "INFO"):
        if k in d:
            out[k.lower()] = text(d[k])
    if "TEMP" in d:
        k = float(__import__("numpy").atleast_1d(d["TEMP"])[0])
        out["temp_c"] = round(k - 273.15, 2) if k > 150 else k   # techsweep stores kelvin
    return out


def text(v):
    """A MATLAB char array (as scipy loads it) or a string, as a str."""
    if isinstance(v, str):
        return v.strip()
    try:
        return "".join(str(c) for c in __import__("numpy").asarray(v).flatten()).strip()
    except Exception:
        return str(v)


def point(t, q):
    d = data(t)
    L, vgs, vds, vsb = (float(q[k]) for k in ("L", "VGS", "VDS", "VSB"))
    for name, v, axis in (("L", L, d["L"]), ("VGS", vgs, d["VGS"]), ("VDS", vds, d["VDS"]), ("VSB", vsb, d["VSB"])):
        check_range(name, v, axis)
    kw = dict(L=L, VGS=vgs, VDS=vds, VSB=vsb)
    gm_id = scalar(t.look_up("GM_ID", **kw))
    id_w = scalar(t.look_up("ID_W", **kw))
    gm_cgg = scalar(t.look_up("GM_CGG", **kw))
    gm_gds = scalar(t.look_up("GM_GDS", **kw))
    vt = scalar(t.look_up("VT", **kw))
    if gm_id is None or id_w is None or id_w <= 0:
        raise ValueError("No drain current at VGS = %g V, VDS = %g V: the device is off or has no VDS, so gm/ID is not"
                         " defined" % (vgs, vds))
    out = {"gm_id": gm_id, "id_w": id_w, "ft": gm_cgg / (2 * math.pi) if gm_cgg is not None else None,
           "gm_gds": gm_gds, "vt": vt, "region": region(gm_id) if gm_id is not None else None}
    if "W" in q and id_w is not None:
        w, ng, m = float(q["W"]), max(1, int(q.get("NG", 1))), max(1, int(q.get("M", 1)))
        out["id"] = id_w * w * m
        out["w_finger"] = w / ng
        out["w_table"] = float(__import__("numpy").atleast_1d(d["W"])[0])
    return out


def size(t, q):
    d = data(t)
    L, gm_id, i_d = float(q["L"]), float(q["GM_ID"]), float(q["ID"])
    vds, vsb = float(q.get("VDS", max(d["VDS"]) / 2)), float(q.get("VSB", 0.0))
    check_range("L", L, d["L"])
    check_range("VDS", vds, d["VDS"])
    check_range("VSB", vsb, d["VSB"])
    if i_d <= 0:
        raise ValueError("ID must be > 0")
    kw = dict(GM_ID=gm_id, L=L, VDS=vds, VSB=vsb)
    id_w = scalar(t.look_up("ID_W", **kw))
    if id_w is None or id_w <= 0:
        raise ValueError("gm/ID = %g is not reached at L = %g um (the table's range)" % (gm_id, L))
    vgs = scalar(t.look_upVGS(**kw))
    gm_cgg = scalar(t.look_up("GM_CGG", **kw))
    w = i_d / id_w / max(1, int(q.get("M", 1)))     # per device: the instance's m copies share ID
    wref = float(__import__("numpy").atleast_1d(d["W"])[0])
    # fingers of about the table's width: ID/W is only the table's at that finger width (W/ng)
    ng = max(1, int(round(w / wref)))
    return {"w": w, "ng": ng, "w_finger": w / ng, "w_table": wref, "vgs": vgs, "id_w": id_w,
            "ft": gm_cgg / (2 * math.pi) if gm_cgg else None, "gm_gds": scalar(t.look_up("GM_GDS", **kw)), "region": region(gm_id)}


def main(argv):
    try:
        q = json.loads(argv[1])
        op = q.get("op")
        if op not in ("info", "point", "size"):
            raise ValueError("op must be info, point or size")
        t = load(q["table"])
        out = {"info": info, "point": lambda t: point(t, q), "size": lambda t: size(t, q)}[op](t)
        out["ok"] = True
    except Exception as e:  # every error goes back as JSON
        out = {"ok": False, "error": "%s: %s" % (type(e).__name__, e) if not isinstance(e, ValueError) else str(e)}
    print(json.dumps(out))
    return 0 if out["ok"] else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv if len(sys.argv) > 1 else [None, "{}"]))
