// AI Usage — turns `ai.usage` into view state. Credentials and every request stay in the host;
// the script only sees numbers and provider names.
var latest = null;
var NAMES = {
  "codex": "Codex",
  "github-copilot": "GitHub Copilot",
  "claude": "Claude",
  "cursor": "Cursor",
  "windsurf": "Windsurf",
  "gemini-code-assist": "Gemini Code Assist"
};
var DEFAULT = ["codex", "github-copilot", "claude", "cursor"];
var OPTIONS = Object.keys(NAMES).map(function (id) { return { value: id, label: NAMES[id] }; });

function selected() {
  var chosen = widget.settings.providers;
  return Array.isArray(chosen) && chosen.length > 0 ? chosen.slice(0, 4) : DEFAULT;
}

// The metric that is used the most.
function top(provider) {
  var best = null;
  (provider.metrics || []).forEach(function (metric) {
    if (!best || metric.utilization > best.utilization) { best = metric; }
  });
  return best;
}

// Everything the views show, computed for the first `limit` selected providers. The script does not
// know the widget's size, so each size's view reads the block of its own limit (`state.by1`..`state.by4`:
// 1 for 1x1 and one-row sizes, 2 for 2x2/3x2/4x2/2x3, 3 for 3x3/4x3, 4 for 2x4/4x4). A shrunk widget keeps
// the saved selection and shows only the first ones that fit.
function build(providers, limit) {
  providers = providers.slice(0, limit);
  var measured = providers.map(function (provider) {
    return { provider: provider, metric: top(provider) };
  }).filter(function (entry) { return entry.metric; });
  // A known account whose login expired: shown as an empty row instead of being hidden.
  var signedOut = providers.filter(function (provider) { return provider.signInRequired; });
  var maxUsed = 0;
  var tight = null;
  var nextReset = 0;
  measured.forEach(function (entry) {
    if (!tight || entry.metric.utilization > maxUsed) { tight = entry; }
    maxUsed = Math.max(maxUsed, entry.metric.utilization);
  });
  var used = Math.round(maxUsed);
  // Every quota (not just each provider's top one) as one flat list for the large tiles.
  var quotas = [];
  providers.forEach(function (provider) {
    (provider.metrics || []).forEach(function (metric) {
      quotas.push({
        label: provider.name + " \u00b7 " + metric.title,
        left: 100 - Math.round(metric.utilization)
      });
      if (metric.resetAt && (!nextReset || metric.resetAt < nextReset)) { nextReset = metric.resetAt; }
    });
    if (provider.signInRequired) { quotas.push({ label: provider.name + " \u00b7 " + provider.error, left: 0 }); }
  });
  var cards = [];
  providers.forEach(function (provider) {
    var metric = top(provider);
    if (metric) {
      cards.push({ name: provider.name, metric: metric.title, left: 100 - Math.round(metric.utilization) });
    } else if (provider.signInRequired) {
      cards.push({ name: provider.name + " \u00b7 " + provider.error, metric: provider.error, left: 0 });
    }
  });
  var state = {
    hasData: measured.length > 0,
    isEmpty: measured.length === 0 && signedOut.length === 0 && !!latest,
    maxUsed: used,
    maxUsedText: used + "%",
    leftNum: 100 - used,
    isLow: measured.length > 0 && (100 - used) < 30,
    leastText: (100 - used) + "%",
    tightName: tight ? tight.provider.name : "",
    tightMetric: tight ? tight.metric.title : "",
    tightLabel: tight ? tight.provider.name + " \u00b7 " + tight.metric.title : "",
    providerCount: measured.length,
    hasNextReset: nextReset > 0,
    nextReset: nextReset,
    caption: measured.length ? measured.map(function (entry) { return entry.provider.name; }).join(" \u00b7 ") : "",
    rows: providers.map(function (provider) {
      var metric = top(provider);
      return {
        title: provider.name,
        value: metric ? Math.round(metric.utilization) + "%" : "--",
        detail: metric ? metric.title : (provider.error || "")
      };
    }),
    chart: measured.map(function (entry) {
      return { label: entry.provider.name, value: Math.round(entry.metric.utilization) };
    }),
    slots: measured.slice(0, 4).map(function (entry) {
      var value = Math.round(entry.metric.utilization);
      return {
        name: entry.provider.name + " \u00b7 " + entry.metric.title,
        used: value,
        usedText: value + "%",
        hasReset: !!entry.metric.resetAt,
        resetAt: entry.metric.resetAt || 0
      };
    })
  };
  for (var i = 0; i < 4; i++) { state["p" + i] = cards[i] || null; }
  for (var j = 0; j < 8; j++) { state["q" + j] = quotas[j] || null; }
  return state;
}

function render() {
  var providers = latest ? latest.providers || [] : [];
  widget.setState({
    providerOptions: OPTIONS,
    by1: build(providers, 1),
    by2: build(providers, 2),
    by3: build(providers, 3),
    by4: build(providers, 4)
  });
}

function read() {
  return host.call("ai.usage", "snapshot", { providers: selected() }).then(function (result) {
    latest = result;
    render();
  }, function () {});
}

// Showing the dashboard asks the host to read again (the host keeps its own short cache).
function refresh() {
  return host.call("ai.usage", "refresh", {}).then(read, read);
}

widget.onSettings(read);
widget.onVisible(refresh);

render();
read();
widget.every(60, read);
