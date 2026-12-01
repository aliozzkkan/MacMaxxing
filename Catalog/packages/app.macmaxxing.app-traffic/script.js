// App Traffic: turns `network.apps` rates and `network.control` rules into view state.
// The host draws everything. Rule actions run inside `widget.onAction` so the host accepts them.
var latestApps = null;
var latestStatus = null;
var selectedId = "";

function fmtScaled(value, suffix) {
  var n = Number(value);
  if (!isFinite(n) || n < 0) { n = 0; }
  var units = ["B", "KB", "MB", "GB"];
  var index = 0;
  while (n >= 1024 && index < units.length - 1) { n = n / 1024; index += 1; }
  var number = index === 0 ? String(Math.round(n)) : n.toFixed(1);
  return number + " " + units[index] + suffix;
}

function fmtRate(bps) { return fmtScaled(bps, "/s"); }
function fmtBytes(bytes) { return fmtScaled(bytes, ""); }

function clamp(value, low, high, fallback) {
  var n = Number(value);
  if (!isFinite(n)) { return fallback; }
  return Math.min(Math.max(n, low), high);
}

function ruleFor(rules, id) {
  var rule = rules && rules[id];
  return rule && typeof rule === "object" ? rule : {};
}

function render() {
  var settings = widget.settings || {};
  var maxRows = clamp(settings.maximumRows, 1, 10, 5);
  var apps = latestApps || {};
  var status = latestStatus || {};
  var rules = status.rules || {};
  var engine = status.engine || "";
  var source = Array.isArray(apps.items) ? apps.items : [];
  var selected = null;

  var all = source.map(function (item) {
    var id = String(item.id || item.bundleID || item.name || "");
    var rule = ruleFor(rules, id);
    var blocked = rule.blocked === true;
    var kbps = Number(rule.limitKBps);
    var limited = !blocked && isFinite(kbps) && kbps > 0;
    var detail = "↓ " + fmtRate(item.downBps) + " · ↑ " + fmtRate(item.upBps);
    if (blocked) { detail += " · ⊘"; }
    else if (limited) { detail += " · ≤ " + fmtRate(kbps * 1024); }
    // Blocked / limited rows swap the app icon for a status symbol.
    var hasMark = blocked || limited;
    var row = {
      id: id,
      name: String(item.name || id),
      icon: hasMark ? "" : (item.icon || ""),
      sym: blocked ? "nosign" : (limited ? "tortoise" : "app"),
      detail: detail,
      blocked: blocked,
      limited: limited,
      limitText: limited ? fmtRate(kbps * 1024) : "",
      downRate: fmtRate(item.downBps),
      upRate: fmtRate(item.upBps),
      totalIn: fmtBytes(item.totalIn),
      totalOut: fmtBytes(item.totalOut)
    };
    if (id === selectedId) { selected = row; }
    return row;
  });

  if (!selected) { selectedId = ""; }
  var shown = all.slice(0, maxRows);
  function top(count) { return shown.slice(0, count); }

  var needsEngine = engine === "needsApproval" || engine === "disabled";
  var unavailable = engine === "unavailable";
  var totalDown = Number(apps.totalDownBps) || 0;
  var totalUp = Number(apps.totalUpBps) || 0;

  widget.setState({
    downRate: fmtRate(totalDown),
    upRate: fmtRate(totalUp),
    downArrow: "↓ " + fmtRate(totalDown),
    upArrow: "↑ " + fmtRate(totalUp),
    totalText: String(all.length),
    topName: shown.length ? shown[0].name : "--",
    items: shown,
    top1: top(1),
    top2: top(2),
    top3: top(3),
    top5: top(5),
    allItems: all.slice(0, 30),
    hintNeeds: needsEngine,
    hintUnavailable: unavailable,
    needsEngine: needsEngine,
    engineUnavailable: unavailable,
    selectedId: selectedId,
    hasSelected: !!selected,
    noSelection: all.length > 0 && !selected,
    selected: selected ? {
      name: selected.name,
      downRate: selected.downRate,
      upRate: selected.upRate,
      totalIn: selected.totalIn,
      totalOut: selected.totalOut,
      blocked: selected.blocked,
      notBlocked: !selected.blocked,
      limited: selected.limited,
      limitText: selected.limitText
    } : null
  });
}

function refreshApps() {
  var sort = widget.settings && widget.settings.sort;
  if (sort !== "down" && sort !== "up") { sort = "total"; }
  return host.call("network.apps", "top", { limit: 30, sort: sort }).then(function (result) {
    latestApps = result && typeof result === "object" ? result : null;
  }, function () {});
}

function refreshStatus() {
  return host.call("network.control", "status", {}).then(function (result) {
    latestStatus = result && typeof result === "object" ? result : null;
  }, function () {});
}

function refresh() {
  return Promise.all([refreshApps(), refreshStatus()]).then(render, render);
}

// Rule changes: call the capability straight away, then re-read the rules.
function control(method, args) {
  host.call("network.control", method, args).then(function () {}, function () {}).then(function () {
    refresh();
  });
}

function bind() {
  try { host.on("network.control", "changed", refresh); } catch (error) {}
}

widget.onSettings(function () { refresh(); });
widget.onVisible(function () { bind(); refresh(); });
widget.onAction(function (name, payload) {
  var id = payload && payload.id ? String(payload.id) : selectedId;
  if (name === "select") {
    selectedId = payload && payload.id ? String(payload.id) : "";
    render();
  } else if (name === "enableEngine") {
    control("enableEngine", {});
  } else if (!id) {
    return;
  } else if (name === "block") {
    control("setBlocked", { id: id, blocked: true });
  } else if (name === "unblock") {
    control("setBlocked", { id: id, blocked: false });
  } else if (name === "limit256") {
    control("setLimit", { id: id, kbps: 256 });
  } else if (name === "limit1024") {
    control("setLimit", { id: id, kbps: 1024 });
  } else if (name === "limit5120") {
    control("setLimit", { id: id, kbps: 5120 });
  } else if (name === "unlimit") {
    control("setLimit", { id: id, kbps: null });
  }
});

bind();
refresh();
widget.every(widget.settings.refreshIntervalSeconds || 2, refresh);
