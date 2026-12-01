// File Shelf: turns `files.shelf` into view state. The host draws everything and owns the files.
var items = [];
var jobs = [];
var KIND_SYMBOLS = { file: "doc", text: "text.alignleft", link: "link" };

function limit() {
  var rows = widget.settings.maximumRows;
  return typeof rows === "number" && rows > 0 ? Math.min(rows, 20) : 6;
}

function sizeText(bytes) {
  if (typeof bytes !== "number") { return ""; }
  if (bytes < 1024) { return bytes + " B"; }
  if (bytes < 1048576) { return Math.round(bytes / 1024) + " KB"; }
  return (bytes / 1048576).toFixed(1) + " MB";
}

function render() {
  var counts = {};
  items.forEach(function (item) { counts[item.kind] = (counts[item.kind] || 0) + 1; });
  var kinds = [{ t: 0, file: counts.file || 0, link: counts.link || 0, text: counts.text || 0 }];
  var shown = items.slice(0, limit());
  var latest = items.length ? items[items.length - 1] : null;
  var job = jobs.length ? jobs[jobs.length - 1] : null;
  var running = job && job.state === "running";
  widget.setState({
    items: shown.map(function (item) {
      return { id: item.id, name: item.name, detail: sizeText(item.size), sym: KIND_SYMBOLS[item.kind] || "doc", icon: item.icon || "", dragHandle: item.file || "" };
    }),
    count: items.length,
    hasItems: items.length > 0,
    latest: latest ? latest.name : "",
    latestFile: latest && latest.file ? latest.file : "",
    hasLatestFile: !!(latest && latest.file),
    kinds: kinds,
    hasJob: !!job,
    jobRunning: !!running,
    jobLine: job ? job.label + " · " + job.title : "",
    jobPercent: job ? Math.round((job.progress || 0) * 100) : 0
  });
}

function refresh() {
  return host.call("files.shelf", "list", {}).then(function (result) {
    items = result.items || [];
    return host.call("files.shelf", "jobs", {}).then(function (state) {
      jobs = state.jobs || [];
    }, function () { jobs = []; });
  }, function () {}).then(render);
}

function fileIds() {
  return items.filter(function (item) { return item.kind === "file"; }).map(function (item) { return item.id; });
}

function call(method, args) {
  return host.call("files.shelf", method, args || {}).then(refresh, function () {});
}

widget.onSettings(render);
widget.onVisible(refresh);

widget.onAction(function (name, payload) {
  var id = payload && payload.id;
  if (name === "dropped" && payload && payload.items) { call("add", { items: payload.items, text: payload.text || "" }); }
  else if (name === "open" && id) { call("open", { id: id }); }
  else if (name === "reveal" && id) { call("reveal", { id: id }); }
  else if (name === "quickLook" && id) { call("quickLook", { id: id }); }
  else if (name === "copyFile" && id) { call("copyFile", { id: id }); }
  else if (name === "copyPath" && id) { call("copyPath", { id: id }); }
  else if (name === "remove" && id) { call("remove", { id: id }); }
  else if (name === "zip" && id) { call("zip", { ids: [id] }); }
  else if (name === "toJPEG" && id) { call("convertImage", { ids: [id], format: "jpeg" }); }
  else if (name === "toPNG" && id) { call("convertImage", { ids: [id], format: "png" }); }
  else if (name === "toHEIC" && id) { call("convertImage", { ids: [id], format: "heic" }); }
  else if (name === "toTIFF" && id) { call("convertImage", { ids: [id], format: "tiff" }); }
  else if (name === "resize1280" && id) { call("resizeImage", { ids: [id], maxEdge: 1280 }); }
  else if (name === "resize640" && id) { call("resizeImage", { ids: [id], maxEdge: 640 }); }
  else if (name === "removeBackground" && id) { call("removeBackground", { ids: [id] }); }
  else if (name === "compressVideo" && id) { call("compressVideo", { ids: [id] }); }
  else if (name === "mergePDF" && id) { call("mergePDF", { ids: [id] }); }
  else if (name === "airDrop" && id) { call("airDrop", { ids: [id] }); }
  else if (name === "zipAll") { call("zip", { ids: fileIds() }); }
  else if (name === "mergeAll") { call("mergePDF", { ids: fileIds() }); }
  else if (name === "cancelJob") {
    jobs.forEach(function (job) { if (job.state === "running") { call("cancelJob", { jobId: job.id }); } });
  }
  else if (name === "clear") { call("clear"); }
  else if (name === "refresh") { refresh(); }
});

host.on("files.shelf", "changed", refresh);
refresh();
widget.every(widget.settings.refreshIntervalSeconds || 10, refresh);
