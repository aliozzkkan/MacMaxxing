// Portable Apps: turns `apps.portable` apps and jobs into view state. The host owns every path, the
// installer and the launcher; the script only sees ids, names, states and error codes.
var CALL = "apps.portable";
var SYMBOLS = { ready: "app", running: "play.circle", missing: "questionmark.folder" };
var ERRORS = ["unsupported", "sandboxed", "noApp", "readOnly", "damaged", "differentApp", "running", "failed"];
var apps = [];
var jobs = [];

function scanVolumes() { return widget.settings.scanVolumes !== false; }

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
  var step = job && state === "running" ? String(job.step || "") : "";
  var code = job && state === "failed" ? String(job.error || "failed") : "";
  if (code && ERRORS.indexOf(code) < 0) { code = "failed"; }
  var running = jobs.filter(function (item) { return item.state === "running"; }).length;
  widget.setState({
    apps: apps.slice(0, 24).map(function (item) {
      return { id: item.id, name: item.name, detail: item.version || "", sym: SYMBOLS[item.state] || "app" };
    }),
    count: apps.length,
    hasApps: apps.length > 0,
    noApps: apps.length === 0,
    hasJobs: jobs.length > 0,
    noJobs: jobs.length === 0,
    hasRunning: running > 0,
    idle: running === 0,
    latest: job ? job.title : "",
    stReading: state === "running" && step === "reading",
    stCopying: state === "running" && step === "copying",
    stVerifying: state === "running" && step === "verifying",
    stWorking: state === "running" && ["reading", "copying", "verifying"].indexOf(step) < 0,
    stDone: state === "done",
    errUnsupported: code === "unsupported",
    errSandboxed: code === "sandboxed",
    errNoApp: code === "noApp",
    errReadOnly: code === "readOnly",
    errDamaged: code === "damaged",
    errDifferentApp: code === "differentApp",
    errRunning: code === "running",
    errFailed: code === "failed"
  });
}

function refresh() {
  return host.call(CALL, "list", { scanVolumes: scanVolumes() }).then(function (result) {
    apps = (result && result.apps) || [];
    jobs = (result && result.jobs) || [];
  }, function () {}).then(render);
}

function call(method, args) {
  return host.call(CALL, method, args || {}).then(refresh, function () {});
}

widget.onSettings(refresh);
widget.onVisible(refresh);

widget.onAction(function (name, payload) {
  var id = payload && payload.id;
  if (name === "dropped" && payload && payload.items) { call("create", { items: payload.items }); }
  else if (name === "choose") { call("choose"); }
  else if (name === "addExisting") { call("addExisting"); }
  else if (name === "launch" && id) { call("launch", { id: id }); }
  else if (name === "reveal" && id) { call("reveal", { id: id }); }
  else if (name === "update" && id) { call("update", { id: id }); }
  else if (name === "remove" && id) { call("remove", { id: id }); }
  else if (name === "forget" && id) { call("forget", { id: id }); }
  else if (name === "clear") { call("dismissJobs"); }
  else if (name === "refresh") { refresh(); }
});

host.on(CALL, "changed", refresh);
refresh();
widget.every(widget.settings.refreshIntervalSeconds || 30, refresh);
