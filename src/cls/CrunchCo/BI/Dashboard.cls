/// The Analytics (DeepSee) dashboard "Freshhold/Monday Morning": one widget per pivot, built from the cubes above (and SCO's cube-free tables).
/// Pivots and the dashboard are folder items of the namespace; Install() recreates them at every start (idempotent) and builds the issue cube.
Class CrunchCo.BI.Dashboard
{

Parameter FOLDER = "Freshhold";

/// [pivot name, widget title, cube, MDX, widget subtype]. Order = reading order on the dashboard (2 columns).
ClassMethod Pivots() [ Language = python ]
{
    return [
        ["Supplier on-time", "Supplier on-time delivery (%)", "SupplierDeliveryCube",
         "SELECT {[Measures].[OnTimeRate]} ON 0, NON EMPTY [supplier].[H1].[name].Members ON 1 FROM [SupplierDeliveryCube]", "barChart"],
        ["Fill rate", "Fill rate: delivered vs in transit", "FillRateCube",
         "SELECT {[Measures].[FillRate],[Measures].[InTransitRate],[Measures].[Ordered],[Measures].[Delivered],[Measures].[InTransit]} ON 0, NON EMPTY [supplier].[H1].[name].Members ON 1 FROM [FillRateCube] %FILTER [inScope].[H1].[flag].&[Yes]", "pivot"],
        ["Expiry buckets", "Stock by days to expiry (units)", "StockExpiryCube",
         "SELECT {[Measures].[Quantity],[Measures].[ExpiringQty]} ON 0, NON EMPTY [bucket].[H1].[label].Members ON 1 FROM [StockExpiryCube]", "columnChart"],
        ["Late sales orders", "Late store orders by customer", "OrderBookCube",
         "SELECT {[Measures].[LateOrders],[Measures].[OrderValue]} ON 0, NON EMPTY [customer].[H1].[name].Members ON 1 FROM [OrderBookCube] %FILTER [lateOrder].[H1].[flag].&[Late]", "pivot"],
        ["Revenue by basket", "Revenue by gift basket", "RevenueCube",
         "SELECT {[Measures].[Revenue]} ON 0, NON EMPTY ORDER([product].[H1].[name].Members,[Measures].[Revenue],BDESC) ON 1 FROM [RevenueCube]", "barChart"],
        ["Humidity by hour", "Humidity forecast: next 72 h (RH %)", "HumidityCube",
         "SELECT {[Measures].[PeakRH],[Measures].[AvgRH]} ON 0, NON EMPTY [hour].[H1].[hour].Members ON 1 FROM [HumidityCube] %FILTER [window].[H1].[flag].&[Next72h]", "lineChart"],
        ["Open issues by type", "Open issues by type", "IssueTypeCube",
         "SELECT {[Measures].[%COUNT]} ON 0, NON EMPTY [kind].[H1].[name].Members ON 1 FROM [IssueTypeCube] %FILTER [status].[H1].[name].&[open]", "pieChart"],
    ]
}

/// Rebuild the issue cube (called after issues change).
ClassMethod Refresh() [ Language = python ]
{
    import iris
    st = iris.cls("%DeepSee.Utils")._BuildCube("IssueTypeCube", 0, 0)
    if not iris.cls("%SYSTEM.Status").IsOK(st): raise RuntimeError(iris.cls("%SYSTEM.Status").GetErrorText(st))
}

/// Create (or replace) the pivots and the dashboard. Returns the dashboard's full name.
ClassMethod Install() As %String [ Language = python ]
{
    import iris
    me = iris.cls(__name__)
    me.Refresh()
    S, U = iris.cls("%SYSTEM.Status"), iris.cls("%DeepSee.UserLibrary.Utils")
    F, dash = "Freshhold", "Freshhold/Monday Morning.dashboard"
    def save(o, what):
        st = o._Save()
        if not S.IsOK(st): raise RuntimeError("%s: %s" % (what, S.GetErrorText(st)))
    for full in [dash, F + "/Humidity forecast.pivot"] + ["%s/%s.pivot" % (F, x[0]) for x in me.Pivots()]:
        if U._FolderItemExists(full): U._DeleteFolderItem(full)
    D = iris.cls("%DeepSee.Dashboard.Definition")._New()
    D.name, D.folderName, D.title, D.description = "Monday Morning", F, "Freshhold: Monday morning", "Supplier on-time, fill rate, expiry, late store orders, revenue, humidity and open issues"
    D.gridCols = D.gridRows = 0
    D.snapGrid, D.widgetBorders = 0, 1
    for k, (name, title, cube, mdx, sub) in enumerate(me.Pivots()):
        p = iris.cls("%DeepSee.Dashboard.Pivot")._New()
        p.name, p.folderName, p.cubeName, p.mdx, p.title = name, F, cube, mdx, title
        p.manualMode, p.userMDX = 1, mdx  # the viewer runs userMDX of a manual pivot; with neither it shows the cube default (only %COUNT)
        save(p, "pivot " + name)
        w = iris.cls("%DeepSee.Dashboard.Widget")._New()
        w.name, w.key, w.title, w.type, w.subtype = "Widget%d" % (k + 1), "%d" % (k + 1), title, "pivot", sub
        w.dataSource = "%s/%s.pivot" % (F, name)
        w.top, w.left, w.width, w.height = 10 + 340 * (k // 2), 10 + 560 * (k % 2), 1110 if k == 6 else 550, 330
        w.showToolbar = 1
        D.widgets.Insert(w)
    save(D, "dashboard")
    return dash
}

/// Caption of column c of a result set (the by-reference label cannot be read from Python).
ClassMethod ColLabel(rs As %DeepSee.ResultSet, c As %Integer) As %String
{
    Set l = ""
    Do rs.%GetOrdinalLabel(.l, 1, c)
    Quit $Get(l,$Get(l(1)))
}

/// Load the dashboard as the viewer does and, for every widget, open its dataSource pivot and run the query the pivot table runs
/// (a manual-mode pivot runs its mdx; anything else would show the cube default). [[widget, subtype, rows, "measure captions joined by |", error]]
ClassMethod Check() [ Language = python ]
{
    import iris
    S, U = iris.cls("%SYSTEM.Status"), iris.cls("%DeepSee.UserLibrary.Utils")
    d = U._OpenFolderItem("Freshhold/Monday Morning.dashboard")
    if d is None: return [["dashboard", "", 0, "", "dashboard not found"]]
    me, out = iris.cls(__name__), []
    for k in range(1, d.widgets.Count() + 1):
        w = d.widgets.GetAt(k)
        p = U._OpenFolderItem(w.dataSource)
        if p is None: out.append([w.title, w.subtype, 0, "", "pivot not found: " + w.dataSource]); continue
        if not p.manualMode or not p.userMDX: out.append([w.title, w.subtype, 0, "", "pivot is not manual-mode with mdx (viewer would show the cube count)"]); continue
        rs = iris.cls("%DeepSee.ResultSet")._New()
        st = rs._PrepareMDX(p.userMDX)
        if S.IsOK(st): st = rs._Execute()
        if not S.IsOK(st): out.append([w.title, w.subtype, 0, "", S.GetErrorText(st)]); continue
        cols = "|".join(str(me.ColLabel(rs, c)) for c in range(1, rs._GetColumnCount() + 1))
        out.append([w.title, w.subtype, rs._GetRowCount(), cols, ""])
    return out
}

}
