// Current Power: turns `power.metrics` readings into view state. The host draws everything.
var latest = null;

function watts(value) { return typeof value === "number" ? value.toFixed(1) + " W" : "--"; }

function render() {
  if (!latest) { return; }
  var battery = latest.batteryWatts;
  var sign = typeof battery === "number" ? (battery > 0 ? "+" : (battery < 0 ? "-" : (latest.charging ? "+" : "-"))) : "";
  var level = latest.insight ? latest.insight.level : "";
  var density = widget.settings.density;
  widget.setState({
    primaryNum: typeof battery === "number" ? sign + Math.abs(battery).toFixed(1) : "--",
    isCharging: !!latest.charging,
    isNotCharging: !latest.charging,
    hasBattery: typeof latest.batteryPercent === "number",
    hasRemaining: !!latest.timeRemaining,
    inNum: typeof latest.incomingW === "number" ? latest.incomingW.toFixed(1) : "--",
    loadNum: typeof latest.systemLoadW === "number" ? latest.systemLoadW.toFixed(1) : "--",
    histPeak: (function () { var m = 0; (latest.history || []).forEach(function (p) { m = Math.max(m, p.in || 0, p.load || 0); }); return m.toFixed(1); })(),
    primary: typeof battery === "number" ? sign + Math.abs(battery).toFixed(1) + " W" : "--",
    incomingText: watts(latest.incomingW),
    loadText: watts(latest.systemLoadW),
    batteryText: typeof latest.batteryPercent === "number" ? "%" + latest.batteryPercent : "--",
    batteryPercent: typeof latest.batteryPercent === "number" ? latest.batteryPercent : 0,
    timeRemaining: latest.timeRemaining,
    adapterName: latest.adapter ? latest.adapter.name : "--",
    flow: latest.flow || [],
    history: (function () { var h = latest.history || []; var peak = 0; h.forEach(function (p) { peak = Math.max(peak, p.in || 0, p.load || 0); }); var k = peak > 0 ? 100 / peak : 1; return h.map(function (p, i) { return { t: i, in: Math.round((p.in || 0) * k), load: Math.round((p.load || 0) * k) }; }); })(), // history: normalized (Charts loses precision on epoch x values)
    insight: latest.insight ? {
      title: latest.insight.title, detail: latest.insight.detail, trend: latest.insight.trend || "",
      isGood: level === "good", isWarning: level === "warning", isCritical: level === "critical",
      isNeutral: level !== "good" && level !== "warning" && level !== "critical"
    } : { title: "", detail: "", trend: "", isGood: false, isWarning: false, isCritical: false, isNeutral: false },
    isDetailed: density === "detailed",
    isNotDetailed: density !== "detailed"
  });
}

function refresh() {
  return host.call("power.metrics", "snapshot", {}).then(function (snapshot) {
    latest = snapshot;
    render();
  }, function () {});
}

host.on("power.metrics", "changed", function (snapshot) {
  latest = snapshot;
  render();
});
widget.onSettings(function () { render(); refresh(); });
widget.onVisible(function () { refresh(); });
refresh();
widget.every(widget.settings.refreshIntervalSeconds || 10, refresh);
