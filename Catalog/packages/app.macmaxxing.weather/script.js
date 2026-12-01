// Weather: turns `weather.current` into view state. The host asks for location access, fetches Open-Meteo
// (at most every 20 minutes) and keeps the last result; this script only shapes it for the views.
var CALL = "weather.current";
var latest = null;

function deg(value) { return typeof value === "number" ? Math.round(value) + "°" : "--"; }
function pad(n) { return (n < 10 ? "0" : "") + n; }
function cityName() { var c = widget.settings.city; return typeof c === "string" ? c.trim() : ""; }
function unitsSetting() { return widget.settings.units === "imperial" ? "imperial" : "metric"; }

function render() {
  var d = latest || {};
  var status = latest ? String(d.status || "offline") : "";
  var ok = status === "ok";
  var imperial = (ok ? d.units : unitsSetting()) === "imperial";
  var hourly = ok && Array.isArray(d.hourly) ? d.hourly : [];
  // The running hour is flagged by the host; only that entry is dropped from the "next hours" strip.
  var next = hourly.filter(function (h) { return h.isCurrent !== true; });

  var cells = {};
  var list = [];
  var i;
  for (i = 0; i < next.length; i += 1) {
    var item = next[i];
    var cell = { hour: String(item.hour), temp: deg(item.temperature), symbol: item.symbol || "cloud" };
    cells["n" + (i + 1)] = cell;
    if (i < 6) {
      list.push({ id: String(item.hour) + "-" + i, title: cell.hour + ":00", detail: cell.temp, sym: cell.symbol });
    }
  }

  var chart = [];
  var minTemp = null;
  var maxTemp = null;
  for (i = 0; i < hourly.length; i += 1) {
    var t = hourly[i].temperature;
    chart.push({ t: hourly[i].t, temp: t });
    if (minTemp === null || t < minTemp) { minTemp = t; }
    if (maxTemp === null || t > maxTemp) { maxTemp = t; }
  }

  var precipNow = ok && d.code >= 51;
  var precipSoon = false;
  for (i = 0; i < next.length; i += 1) { if (next[i].code >= 51) { precipSoon = true; } }
  var feelsDelta = ok && typeof d.feelsLike === "number" ? Math.round(d.feelsLike - d.temperature) : 0;
  var trend = hourly.length >= 6 ? hourly[hourly.length - 1].temperature - hourly[0].temperature : 0;

  // One short, data-derived comment: precipitation first, then feels-like gap, then the trend.
  var insight = "steady";
  if (precipNow) { insight = "rainNow"; }
  else if (precipSoon) { insight = "rain"; }
  else if (feelsDelta <= -3) { insight = "feelsLower"; }
  else if (feelsDelta >= 3) { insight = "feelsHigher"; }
  else if (trend >= 3) { insight = "warming"; }
  else if (trend <= -3) { insight = "cooling"; }

  var fetched = ok && typeof d.fetchedAt === "number" ? new Date(d.fetchedAt * 1000) : null;

  var state = {
    isLoading: !latest,
    hasData: ok,
    noLocation: status === "needsLocation" || status === "denied",
    needsLocation: status === "needsLocation",
    denied: status === "denied",
    notFound: status === "notFound",
    offline: !!latest && !ok && status !== "needsLocation" && status !== "denied" && status !== "notFound",
    isStale: ok && d.isStale === true,
    isFresh: ok && d.isStale !== true,
    symbol: ok ? d.symbol : "cloud.slash",
    tempText: ok ? deg(d.temperature) : "--",
    feelsText: ok ? deg(d.feelsLike) : "--",
    highText: ok ? deg(d.high) : "--",
    lowText: ok ? deg(d.low) : "--",
    condText: ok ? String(d.condition) : "",
    placeText: ok && d.place ? String(d.place) : "",
    windText: ok && typeof d.windSpeed === "number" ? Math.round(d.windSpeed) + (imperial ? " mph" : " km/h") : "--",
    humidityText: ok && typeof d.humidity === "number" ? Math.round(d.humidity) + "%" : "--",
    unitSymbol: imperial ? "°F" : "°C",
    updatedText: fetched ? pad(fetched.getHours()) + ":" + pad(fetched.getMinutes()) : "--",
    minHourlyText: deg(minTemp),
    maxHourlyText: deg(maxTemp),
    feelsDelta: String(Math.abs(feelsDelta)),
    trendDelta: String(Math.abs(Math.round(trend))),
    hourlyChart: chart,
    nextList2: list.slice(0, 2),
    nextList3: list.slice(0, 3),
    insightRainNow: insight === "rainNow",
    insightRain: insight === "rain",
    insightFeelsLower: insight === "feelsLower",
    insightFeelsHigher: insight === "feelsHigher",
    insightWarming: insight === "warming",
    insightCooling: insight === "cooling",
    insightSteady: ok && insight === "steady"
  };
  for (var key in cells) { state[key] = cells[key]; }
  widget.setState(state);
}

function refresh() {
  return host.call(CALL, "snapshot", { city: cityName(), units: unitsSetting() }).then(function (result) {
    latest = result && typeof result === "object" ? result : { status: "offline" };
    render();
  }, function () {
    latest = { status: "offline" };
    render();
  });
}

widget.onSettings(function () { refresh(); });
widget.onVisible(function () { refresh(); });
widget.onAction(function (name) {
  if (name === "requestAccess") {
    host.call(CALL, "requestAccess", {}).then(refresh, refresh);
  }
});

refresh();
widget.every(600, refresh);
