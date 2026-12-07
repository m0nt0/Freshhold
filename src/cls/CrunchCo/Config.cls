/// Business clock and dataset choice, shared by the Loader and every query that needs "today".
Class CrunchCo.Config
{

/// "official" (default) or "demo": ^CrunchCo("dataset") (IPM installs) wins over the FRESHHOLD_DATASET environment variable.
ClassMethod Dataset() As %String [ Language = python ]
{
    import iris, os
    v = iris.gref("^CrunchCo").get(["dataset"]) or os.environ.get("FRESHHOLD_DATASET") or "official"
    return v.strip().lower()
}

/// Business date "now" as UTC "YYYY-MM-DD HH:MM:SS": ^CrunchCo("asOf") when set (the official snapshot pins it
/// to 2026-12-11 23:59:59), else the real clock (demo data is shifted to the real clock at load).
ClassMethod AsOf() As %String [ Language = python ]
{
    import iris
    from datetime import datetime, timezone
    return iris.gref("^CrunchCo").get(["asOf"]) or datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
}

/// Weather source for the production and refreshes: ^CrunchCo("weatherSource") when set, else "recorded" on the official
/// snapshot (pinned asOf: live forecasts would change its numbers every hour) and "live" on demo data.
ClassMethod WeatherSource() As %String [ Language = python ]
{
    import iris
    return iris.gref("^CrunchCo").get(["weatherSource"]) or ("recorded" if iris.cls(__name__).Dataset() == "official" else "live")
}

/// Days of life a lot must have left to ship (contest Task 2): a lot is shippable when its expiration day is on or after asOf day + ShipDays.
ClassMethod ShipDays() As %Integer
{
    Quit 21
}

/// Sales order statuses that are not fully shipped (compared case-insensitively; official data has OPEN / PARTIALSHIP, FULLSHIP, CLOSED).
ClassMethod OpenStatuses() As %String
{
    Quit "open,partialship"
}

}
