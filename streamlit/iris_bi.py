"""Run IRIS BI (DeepSee) from outside IRIS over its REST API: /api/deepsee/v3/<namespace>/...

Reusable and generic: MDX queries, saved pivots, saved dashboards (widgets -> pivots -> DataFrames).
Needs only `requests` and `pandas`; Basic auth. Any namespace, any cube, any dashboard.
"""
import pandas as pd
import requests


class IrisBI:
    def __init__(self, host="localhost", port=52773, namespace="SC", user="_SYSTEM", password="SYS", timeout=60):
        self.base = f"http://{host}:{port}/api/deepsee/v3/{namespace}"
        self.s = requests.Session()
        self.s.auth = (user, password)
        self.timeout = timeout

    def _call(self, method, path, body=None):
        r = self.s.request(method, f"{self.base}/{path}", json=body, timeout=self.timeout)
        r.raise_for_status()
        d = r.json()
        err = d.get("Info", {}).get("Error")
        if err:
            raise RuntimeError(err["ErrorMessage"] if isinstance(err, dict) else err)
        return d

    def mdx(self, query):
        """Run an MDX query; returns a DataFrame (rows = ON 1 members, columns = ON 0 members)."""
        return to_frame(self._call("POST", "Data/MDXExecute", {"MDX": query}))

    def pivot(self, name):
        """Run a saved pivot by folder path, e.g. 'Freshhold/Fill rate' (with or without '.pivot')."""
        return to_frame(self._call("POST", "Data/PivotExecute", {"PIVOT": name.removesuffix(".pivot")}))

    def pivot_mdx(self, name):
        """The MDX a saved pivot runs (a manual pivot runs userMDX, else the generated mdx)."""
        r = self._call("GET", "Data/GetPivot/" + name.removesuffix(".pivot") + ".pivot")["Result"]
        return r.get("userMDX") or r.get("mdx") or ""

    def dashboards(self):
        """Full names of the saved dashboards, e.g. ['Freshhold/Monday Morning']."""
        return [d["fullName"] for d in self._call("GET", "Info/Dashboards")["Result"]["Dashboards"]]

    def dashboard(self, name):
        """Definition of a saved dashboard: title and widgets (name, type, subtype, title, dataSource, baseMDX...)."""
        return self._call("GET", "Data/GetDashboard/" + name.removesuffix(".dashboard") + ".dashboard")["Result"]

    def widget(self, w):
        """(DataFrame, MDX) of a pivot widget: its saved pivot, else its own baseMDX. None for non-pivot widgets (KPI, meters)."""
        src = w.get("dataSource", "")
        if src.endswith(".pivot"):
            return self.pivot(src), self.pivot_mdx(src)
        if w.get("baseMDX"):
            return self.mdx(w["baseMDX"]), w["baseMDX"]
        return None


def _label(tuple_):
    return " / ".join(m["Name"] for m in tuple_["Members"])


def to_frame(d):
    """DeepSee result JSON -> DataFrame. Cells come row by row; empty cells become NaN, values are the raw numbers."""
    axes = d["Result"]["Axes"]
    cols = [_label(t) for t in axes[0]["Tuples"]] if axes else []
    rows = [_label(t) for t in axes[1]["Tuples"]] if len(axes) > 1 else [""]
    cells = d["Result"].get("CellData", [])
    vals = [c.get("ValueLogical", "") for c in cells]
    vals = [float("nan") if v in ("", None) else v for v in vals]
    n = max(len(cols), 1) * len(rows)
    vals = (vals + [float("nan")] * n)[:n]
    if not cols:  # slicer-only or single-cell query
        cols = ["Value"]
    return pd.DataFrame([vals[i * len(cols):(i + 1) * len(cols)] for i in range(len(rows))], index=rows, columns=cols)
