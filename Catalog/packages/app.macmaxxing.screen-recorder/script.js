// Screen Recorder: mirrors `screen.recorder`. The app owns the ScreenCaptureKit session, the countdown, the
// files and the live activity; this script only forwards choices and draws the state. The audio and countdown
// settings are written to the recorder's own settings, so Ayarlar > Araçlar shows the same values.
var CALL = "screen.recorder";
var latest = null;
var recent = [];
var bound = false;
var lastSeen = "";

function settingsConfig() {
  var s = widget.settings || {};
  return {
    defaultTarget: s.defaultTarget === "window" || s.defaultTarget === "area" ? s.defaultTarget : "display",
    systemAudio: s.systemAudio === true,
    microphone: s.microphone === true,
    countdown: s.countdown !== false
  };
}
// Only a real change is forwarded, so a script start never overwrites what the recorder saved.
var applied = JSON.stringify(settingsConfig());

function render() {
  var d = latest || {};
  var mode = d.state || "idle";
  var last = d.last && typeof d.last === "object" ? d.last : null;
  var options = d.options || {};
  var canRecord = mode === "idle" || mode === "finished" || mode === "failed";
  var target = settingsConfig().defaultTarget;
  var audioSystem = options.systemAudio === true;
  var audioMic = options.microphone === true;
  widget.setState({
    unavailable: mode === "unavailable",
    showIdle: mode === "idle",
    showPreparing: mode === "preparing",
    showRecording: mode === "recording",
    showFinishing: mode === "finishing",
    showFinished: mode === "finished",
    showFailed: mode === "failed",
    canRecord: canRecord,
    countdown: String(d.countdown || 0),
    startedAt: typeof d.startedAt === "number" ? d.startedAt : 0,
    targetLine: typeof d.target === "string" ? d.target : "",
    errorText: typeof d.error === "string" ? d.error : "",
    tDisplay: target === "display",
    tWindow: target === "window",
    tArea: target === "area",
    audioSystem: audioSystem,
    audioMic: audioMic,
    audioNone: !audioSystem && !audioMic,
    hasLast: !!last,
    lastVisible: !!last && canRecord,
    lastIdle: !!last && (mode === "idle" || mode === "failed"),
    lastName: last ? last.name : "",
    lastDuration: last ? last.durationText : "",
    lastLine: last ? last.durationText + " · " + last.sizeText : "",
    lastDate: last ? last.dateText : "",
    recent: recent
  });
}

function apply(status) {
  if (status && typeof status === "object") {
    latest = status;
    var key = status.last && status.last.fileName ? status.last.fileName : "";
    if (key !== lastSeen) { lastSeen = key; refreshRecent(); }
  }
  render();
}
function fail(error) { console.log("screen.recorder failed: " + (error && error.message)); }
function refresh() { return host.call(CALL, "status", {}).then(apply, fail); }
function refreshRecent() {
  host.call(CALL, "recent", { limit: 5 }).then(function (payload) {
    var list = payload && Array.isArray(payload.recordings) ? payload.recordings : [];
    recent = list.map(function (item) { return { id: item.id, title: item.title, detail: item.detail, symbol: "film" }; });
    render();
  }, fail);
}

function bind() {
  if (bound) { return; }
  bound = true;
  try { host.on(CALL, "changed", apply); } catch (error) { bound = false; }
}

widget.onSettings(function () {
  render();
  var current = JSON.stringify(settingsConfig());
  if (current === applied) { return; }
  applied = current;
  host.call(CALL, "configure", settingsConfig()).then(apply, fail);
});

widget.onVisible(function () { bind(); refresh(); refreshRecent(); });
widget.onAction(function (name, payload) {
  var id = payload && typeof payload.id === "string" ? payload.id : "";
  if (name === "record") { host.call(CALL, "start", { target: settingsConfig().defaultTarget }).then(apply, fail); }
  else if (name === "stop") { host.call(CALL, "stop", {}).then(apply, fail); }
  else if (name === "cancel") { host.call(CALL, "cancel", {}).then(apply, fail); }
  else if (name === "open") { host.call(CALL, "openLast", {}).then(refresh, fail); }
  else if (name === "reveal") { host.call(CALL, "revealLast", {}).then(refresh, fail); }
  else if (name === "shelf") { host.call(CALL, "addLastToShelf", {}).then(refresh, fail); }
  else if (name === "openRecording" && id) { host.call(CALL, "openLast", { name: id }).then(refresh, fail); }
  else if (name === "revealRecording" && id) { host.call(CALL, "revealLast", { name: id }).then(refresh, fail); }
  else if (name === "shelfRecording" && id) { host.call(CALL, "addLastToShelf", { name: id }).then(refresh, fail); }
});

bind();
refresh();
refreshRecent();
// A finished recording returns to the record button after a while; the app decides when.
widget.every(15, refresh);
