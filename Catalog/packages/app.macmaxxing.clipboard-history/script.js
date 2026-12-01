// Clipboard History: turns `clipboard.history` into view state. The host draws everything.
var KIND_SYMBOLS = { text: "text.alignleft", file: "doc", image: "photo", link: "link" };
var items = [];
var feedback = {};
var feedbackTicks = 0;
var query = "";

function limit() {
  var rows = widget.settings.maximumRows;
  return typeof rows === "number" && rows > 0 ? Math.min(rows, 100) : 20;
}

// A display form of a title that fits `max` characters without an ellipsis: links lose scheme,
// "www." and query; text keeps its first words; files keep their extension.
function fit(kind, title, max) {
  var text = String(title || "").replace(/\s+/g, " ").trim();
  if (kind === "link") {
    text = text.replace(/^[a-z][a-z0-9+.-]*:\/\//i, "").replace(/^www\./i, "").split("?")[0].split("#")[0].replace(/\/$/, "");
  }
  if (text.length <= max) { return text; }
  if (kind === "file" || kind === "image") {
    var dot = text.lastIndexOf(".");
    if (dot > 0 && text.length - dot <= 6) { return text.slice(0, Math.max(1, max - (text.length - dot))) + text.slice(dot); }
  }
  if (kind === "link") {
    var parts = text.split("/");
    var out = parts[0];
    for (var i = 1; i < parts.length && (out + "/" + parts[i]).length <= max; i += 1) { out += "/" + parts[i]; }
    return out.length <= max ? out : out.slice(0, max);
  }
  var words = text.split(" ");
  var line = words[0];
  for (var j = 1; j < words.length && (line + " " + words[j]).length <= max; j += 1) { line += " " + words[j]; }
  line = line.length <= max ? line : line.slice(0, max);
  return line.replace(/[\s&|:;,\-]+$/, "");
}

function shortRows(max, count, withDetail) {
  return items.slice(0, count).map(function (item) {
    return {
      id: item.id,
      title: fit(item.kind, item.title, max),
      detail: withDetail ? (item.detail || "") : "",
      sym: item.pinned ? "pin.fill" : KIND_SYMBOLS[item.kind] || "doc",
      image: item.image || ""
    };
  });
}

function render() {
  var counts = {};
  items.forEach(function (item) { counts[item.kind] = (counts[item.kind] || 0) + 1; });
  var kinds = [{ t: 0, text: counts.text || 0, link: counts.link || 0, file: counts.file || 0, image: counts.image || 0 }];
  var rows = items.map(function (item) {
    return { id: item.id, title: item.title, detail: item.detail || "", sym: item.pinned ? "pin.fill" : KIND_SYMBOLS[item.kind] || "doc", image: item.image || "" };
  });
  widget.setState({
    items: rows,
    list2x2: shortRows(19, 4, false),
    list3x2: shortRows(31, 4, false),
    list3x3: shortRows(33, 6, false),
    list4x3: shortRows(46, 5, false),
    list4: shortRows(46, 4, true),
    list4x4: shortRows(46, 9, false),
    list7: shortRows(46, 7, true),
    count: items.length,
    hasItems: items.length > 0,
    latest: items.length ? items[0].title : "",
    latestSym: rows.length ? rows[0].sym : "doc",
    latestDetail: rows.length ? rows[0].detail : "",
    kinds: kinds,
    feedback: feedback
  });
}

function refresh() {
  if (feedbackTicks > 0 && --feedbackTicks === 0) { feedback = {}; }
  return host.call("clipboard.history", "list", { query: query, limit: limit() }).then(function (result) {
    items = result.items || [];
    render();
  }, function () {});
}

function done(id) {
  feedback = {};
  feedback[id] = true;
  feedbackTicks = 2;
  render();
}

function configure() {
  var s = widget.settings;
  return host.call("clipboard.history", "configure", {
    captureText: s.captureText !== false,
    captureFiles: s.captureFiles !== false,
    captureImages: s.captureImages !== false,
    ignoreConcealed: s.ignoreConcealed !== false,
    retentionHours: s.clipboardRetentionHours || 0,
    autoClearMinutes: s.clipboardAutoClearMinutes || 0,
    ignoredApps: s.ignoredClipboardApps || []
  }).then(function () {}, function (error) { console.log("configure failed: " + error.message); });
}

widget.onSettings(function () {
  configure();
  refresh();
});

widget.onVisible(refresh);

widget.onAction(function (name, payload) {
  var id = payload && payload.id;
  if (name === "search") {
    query = typeof payload === "string" ? payload : "";
    refresh();
  } else if (name === "copy" && id) {
    host.call("clipboard.history", "copy", { id: id }).then(function () { done(id); }, function () {});
  } else if (name === "copyClean" && id) {
    host.call("clipboard.history", "copyCleanLink", { id: id }).then(function () { done(id); }, function () {});
  } else if (name === "paste" && id) {
    host.call("clipboard.history", "paste", { id: id }).then(function () {}, function () {});
  } else if (name === "pin" && id) {
    host.call("clipboard.history", "togglePin", { id: id }).then(refresh, function () {});
  } else if (name === "clear") {
    host.call("clipboard.history", "clear", {}).then(refresh, function () {});
  } else if (name === "refresh") {
    refresh();
  }
});

host.on("clipboard.history", "changed", refresh);
refresh();
widget.every(widget.settings.refreshIntervalSeconds || 10, refresh);
