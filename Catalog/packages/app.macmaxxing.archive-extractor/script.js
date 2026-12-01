// Archive Extractor: turns `files.archive` jobs into view state. The host unpacks the archives and
// owns every path; the script only sees names, states and error codes.
var CALL = "files.archive";
var SYMBOLS = { running: "arrow.triangle.2.circlepath", done: "checkmark.circle", failed: "exclamationmark.triangle", cancelled: "xmark.circle" };
var ERRORS = ["unsupported", "encrypted", "unsafe", "failed"];
var jobs = [];

function revealWhenDone() { return widget.settings.revealWhenDone !== false; }

// The job the status line talks about: the newest running one, else the newest of all.
function focus() {
  var chosen = null;
  jobs.forEach(function (job) { if (job.state === "running") { chosen = job; } });
  if (!chosen && jobs.length) { chosen = jobs[jobs.length - 1]; }
  return chosen;
}

function render() {
  var job = focus();
  var state = job ? job.state : "";
  var code = job && state === "failed" ? String(job.error || "failed") : "";
  if (code && ERRORS.indexOf(code) < 0) { code = "failed"; }
  var running = jobs.filter(function (item) { return item.state === "running"; }).length;
  widget.setState({
    jobs: jobs.slice().reverse().slice(0, 12).map(function (item) {
      return { id: item.id, name: item.title, sym: SYMBOLS[item.state] || "archivebox" };
    }),
    count: jobs.length,
    hasJobs: jobs.length > 0,
    noJobs: jobs.length === 0,
    hasRunning: running > 0,
    idle: running === 0,
    latest: job ? job.title : "",
    stRunning: state === "running",
    stDone: state === "done",
    stCancelled: state === "cancelled",
    errUnsupported: code === "unsupported",
    errEncrypted: code === "encrypted",
    errUnsafe: code === "unsafe",
    errFailed: code === "failed"
  });
}

function refresh() {
  return host.call(CALL, "jobs", {}).then(function (result) {
    jobs = (result && result.jobs) || [];
  }, function () {}).then(render);
}

function call(method, args) {
  return host.call(CALL, method, args || {}).then(refresh, function () {});
}

widget.onSettings(render);
widget.onVisible(refresh);

widget.onAction(function (name, payload) {
  var id = payload && payload.id;
  if (name === "dropped" && payload && payload.items) { call("extract", { items: payload.items, reveal: revealWhenDone() }); }
  else if (name === "choose") { call("choose", { reveal: revealWhenDone() }); }
  else if (name === "reveal" && id) { call("reveal", { jobId: id }); }
  else if (name === "open" && id) { call("open", { jobId: id }); }
  else if (name === "cancelJob") {
    if (id) { call("cancelJob", { jobId: id }); }
    else { jobs.forEach(function (job) { if (job.state === "running") { call("cancelJob", { jobId: job.id }); } }); }
  }
  else if (name === "clear") { call("dismissJobs"); }
  else if (name === "refresh") { refresh(); }
});

host.on(CALL, "changed", refresh);
refresh();
widget.every(widget.settings.refreshIntervalSeconds || 30, refresh);
