// Quick Notes: mirrors the app's Quick Notes pages (`notes.scratchpad`). The host owns the notes, so the
// notes window and this widget always show the same text; the script only shapes state for the views.
var CALL = "notes.scratchpad";
var items = [];
var count = 0;
var selectedId = "";
var selTitle = "";
var selText = "";
var editorHandle = "";
var editorFor = "";
var previewing = false;
var bound = false;

function cleanLine(text) {
  return String(text || "").replace(/^[#>\-\*\+\s]+/, "").replace(/[*_`~]/g, "").replace(/\s+/g, " ").trim();
}

function nonEmptyLines(text) {
  return String(text || "").split("\n").map(function (line) { return line.trim(); }).filter(function (line) { return line.length > 0; });
}

function rowFor(item) {
  var lines = nonEmptyLines(item.preview);
  return { id: item.id, title: item.title || "", detail: lines.length ? cleanLine(lines[0]).slice(0, 80) : "" };
}

function render() {
  var rows = items.map(rowFor);
  var latest = items.length ? items[0] : null;
  var latestLines = latest ? nonEmptyLines(latest.preview) : [];
  var hasContent = items.some(function (item) { return nonEmptyLines(item.preview).length > 0; });
  var lines = nonEmptyLines(selText);
  var markdown = widget.settings.renderMarkdown !== false;
  widget.setState({
    count: count,
    notes: rows,
    selectedId: selectedId,
    hasNotes: hasContent,
    noNotes: !hasContent,
    latestLine: latestLines.length ? cleanLine(latestLines[0]).slice(0, 120) : "",
    selTitle: selTitle,
    selText: selText.slice(0, 4000),
    selHead: lines.slice(0, 3).join("\n"),
    selTail: lines.slice(-4).join("\n"),
    selEmpty: lines.length === 0,
    selHas: lines.length > 0,
    mdOn: markdown,
    mdOff: !markdown,
    editorHandle: editorHandle,
    showEditor: editorHandle !== "" && !previewing,
    showPreview: previewing,
    isEditing: !previewing
  });
}

function loadEditor() {
  if (!selectedId || editorFor === selectedId) { return Promise.resolve(); }
  var wanted = selectedId;
  return host.call(CALL, "editor", { id: wanted }).then(function (result) {
    if (result && wanted === selectedId) { editorHandle = result.handle || ""; editorFor = wanted; }
  }, function () {});
}

function loadSelected() {
  if (!selectedId) {
    selTitle = "";
    selText = "";
    editorHandle = "";
    editorFor = "";
    render();
    return Promise.resolve();
  }
  var wanted = selectedId;
  return host.call(CALL, "read", { id: wanted }).then(function (note) {
    if (wanted !== selectedId) { return; }
    selTitle = note.title || "";
    selText = note.text || "";
    render();
  }, function () {
    // The note is gone (deleted elsewhere): fall back to the newest one.
    selectedId = "";
    refresh();
  }).then(loadEditor).then(render);
}

function refresh() {
  return host.call(CALL, "list", { limit: 50 }).then(function (result) {
    items = (result && result.items) || [];
    count = (result && result.count) || items.length;
    var known = items.some(function (item) { return item.id === selectedId; });
    if (!known) { selectedId = items.length ? items[0].id : ""; editorFor = ""; }
    return loadSelected();
  }, function () {});
}

function bind() {
  if (bound) { return; }
  bound = true;
  try { host.on(CALL, "changed", function () { refresh(); }); } catch (error) { bound = false; }
}

widget.onSettings(render);
widget.onVisible(function () { bind(); refresh(); });

widget.onAction(function (name, payload) {
  var id = payload && payload.id;
  if (name === "append") {
    var text = typeof payload === "string" ? payload : "";
    if (!text.trim()) { return; }
    host.call(CALL, "append", { text: text, id: selectedId || undefined }).then(refresh, function () {});
  } else if (name === "select" && id) {
    selectedId = id;
    previewing = false;
    loadSelected();
  } else if (name === "new") {
    host.call(CALL, "create", {}).then(function (result) {
      if (result && result.id) { selectedId = result.id; editorFor = ""; previewing = false; }
      return refresh();
    }, function () {});
  } else if (name === "saved") {
    // The editor saved its text into the handle after the last edit; hand it to the note.
    if (!selectedId || !payload || payload.handle !== editorHandle) { return; }
    host.call(CALL, "commit", { id: selectedId, handle: editorHandle }).then(function () {
      return host.call(CALL, "read", { id: selectedId });
    }, function () {}).then(function (note) {
      if (note) { selText = note.text || ""; selTitle = note.title || ""; render(); }
    }, function () {});
  } else if (name === "togglePreview") {
    previewing = !previewing;
    render();
  } else if (name === "delete") {
    var target = id || selectedId;
    if (!target) { return; }
    host.call(CALL, "delete", { id: target }).then(function () {
      if (target === selectedId) { selectedId = ""; editorFor = ""; }
      return refresh();
    }, function () {});
  } else if (name === "openWindow") {
    host.call(CALL, "open", { id: id || selectedId || undefined }).then(function () {}, function () {});
  }
});

bind();
refresh();
widget.every(60, refresh);
