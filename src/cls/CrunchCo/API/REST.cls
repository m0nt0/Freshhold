/// Dispatcher for /api/crunchco/v1. Each feature owns its own sub-class.
Class CrunchCo.API.REST Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/warehouses" Method="GET" Call="CrunchCo.API.Warehouse:List"/>
<Route Url="/suppliers" Method="GET" Call="CrunchCo.API.Warehouse:Suppliers"/>
<Route Url="/shipments/in-transit" Method="GET" Call="CrunchCo.API.InTransit:List"/>
<Route Url="/shipments/:uid/simulate" Method="POST" Call="CrunchCo.API.InTransit:Simulate"/>
<Route Url="/tracking/speed" Method="POST" Call="CrunchCo.API.InTransit:Speed"/>
<Route Url="/brief" Method="GET" Call="CrunchCo.API.Today:Brief"/>
<Route Url="/page" Method="GET" Call="CrunchCo.API.Today:Page"/>
<Route Url="/kpis" Method="GET" Call="CrunchCo.API.Today:Kpis"/>
<Route Url="/issues/:uid/analysis" Method="GET" Call="CrunchCo.API.Today:Analysis"/>
<Route Url="/issues/:uid/close" Method="POST" Call="CrunchCo.API.Today:Close"/>
<Route Url="/issues/:uid/reopen" Method="POST" Call="CrunchCo.API.Today:Reopen"/>
<Route Url="/lots/next" Method="GET" Call="CrunchCo.API.Inventory:NextLot"/>
<Route Url="/demo/presence" Method="POST" Call="CrunchCo.API.Demo:Presence"/>
<Route Url="/demo/reset" Method="POST" Call="CrunchCo.API.Demo:Reset"/>
<Route Url="/sco/(.*)" Method="GET" Call="CrunchCo.API.Today:Sco"/>
<Map Prefix="/inventory" Forward="CrunchCo.API.Inventory"/>
<Map Prefix="/humidity" Forward="CrunchCo.API.Humidity"/>
</Routes>
}

}
