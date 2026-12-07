import json
import math
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from iris_bi import to_frame  # noqa: E402

FX = pathlib.Path(__file__).parent / "fixtures"
load = lambda n: json.loads((FX / n).read_text())


def test_pivot_late_orders_sum_97():
    df = to_frame(load("pivot_late_orders.json"))
    assert list(df.columns) == ["Late orders", "Order value"]
    assert df["Late orders"].sum() == 97


def test_mdx_fill_rate_cocoa_ridge():
    df = to_frame(load("mdx_fill_rate.json"))
    r = df.loc["Cocoa Ridge Chocolatiers"]
    assert round(r["FillRate"], 2) == 91.39 and round(r["InTransitRate"], 2) == 7.84


def test_empty_cells_are_nan_and_short_result_padded():
    d = {"Result": {"Axes": [{"Tuples": [{"Members": [{"Name": "A"}]}, {"Members": [{"Name": "B"}]}]},
                             {"Tuples": [{"Members": [{"Name": "x"}, {"Name": "y"}]}]}],
                    "CellData": [{"ValueLogical": ""}]}}
    df = to_frame(d)
    assert df.index[0] == "x / y" and df.shape == (1, 2) and math.isnan(df.iloc[0, 0]) and math.isnan(df.iloc[0, 1])


def test_dashboard_fixture_lists_pivot_widgets():
    ws = load("dashboard.json")["Result"]["widgets"]
    assert len(ws) == 7 and all(w["dataSource"].endswith(".pivot") for w in ws)
