// Focus Timer: mirrors the app-wide Pomodoro service (`focus.timer`). The service owns the clock, the
// phases, the notifications and today's session log, so it keeps running while the panel is closed.
var CALL = "focus.timer";
var latest = null;
var bound = false;

function pad(n) { return (n < 10 ? "0" : "") + n; }
function clock(seconds) {
  var s = Math.max(0, Math.round(seconds));
  return pad(Math.floor(s / 60)) + ":" + pad(s % 60);
}
function number(value, fallback) {
  var n = Number(value);
  return isFinite(n) ? n : fallback;
}

function configFromSettings() {
  var s = widget.settings || {};
  return {
    focusMinutes: number(s.focusMinutes, 25),
    shortBreakMinutes: number(s.shortBreakMinutes, 5),
    longBreakMinutes: number(s.longBreakMinutes, 15),
    sessionsBeforeLongBreak: number(s.sessionsBeforeLongBreak, 4),
    autoStartBreaks: s.autoStartBreaks !== false,
    notifications: s.notificationsEnabled !== false
  };
}

// Only a real change in settings is forwarded, so a script start never overwrites what the service saved.
var applied = JSON.stringify(configFromSettings());

function render() {
  var d = latest || {};
  var has = !!latest;
  var running = d.runState === "running";
  var paused = d.runState === "paused";
  var idle = has && !running && !paused;
  var focus = d.phase === "focus" || !has;
  var shortBreak = d.phase === "shortBreak";
  var longBreak = d.phase === "longBreak";
  var total = number(d.totalSeconds, 1500);
  var remaining = number(d.remainingSeconds, total);
  var endsAt = typeof d.endsAt === "number" ? d.endsAt : 0;
  if (running && endsAt > 0) { remaining = Math.max(0, Math.ceil(endsAt - Date.now() / 1000)); }
  var progress = total > 0 ? Math.max(0, Math.min(100, Math.round(((total - remaining) / total) * 100))) : 0;
  var perCycle = number(d.config && d.config.sessionsBeforeLongBreak, 4);
  var inCycle = number(d.completedInCycle, 0);
  var completed = number(d.completedToday, 0);
  var minutes = number(d.minutesToday, 0);
  var hourly = Array.isArray(d.hourly) ? d.hourly.slice(-8) : [];
  var current = focus ? Math.min(inCycle + 1, perCycle) : Math.min(inCycle, perCycle);
  var idleFocus = idle && focus;

  widget.setState({
    isRunning: running,
    isPaused: paused,
    isIdle: idle,
    notRunning: !running,
    isFocus: focus,
    isShort: shortBreak,
    isLong: longBreak,
    isBreak: shortBreak || longBreak,
    idleFocus: idleFocus,
    idleBreak: idle && !focus,
    canSkip: !idleFocus,
    endsAt: running ? endsAt : 0,
    remainingText: clock(remaining),
    lengthText: Math.round(total / 60) + "",
    progress: progress,
    cycleText: current + "/" + perCycle,
    untilLong: String(Math.max(0, perCycle - inCycle)),
    showLongSoon: focus && perCycle - inCycle > 0 && inCycle > 0,
    completedToday: String(completed),
    minutesToday: String(minutes),
    hasSessions: hourly.length > 0,
    noSessions: hourly.length === 0,
    hourly: hourly,
    insightBreak: shortBreak || longBreak,
    insightNone: focus && completed === 0,
    insightSome: focus && completed > 0
  });
}

function apply(snapshot) { latest = snapshot && typeof snapshot === "object" ? snapshot : null; render(); }
function fail(error) { console.log("focus.timer failed: " + (error && error.message)); }
function refresh() { return host.call(CALL, "snapshot", {}).then(apply, function () {}); }

function bind() {
  if (bound) { return; }
  bound = true;
  try { host.on(CALL, "changed", apply); } catch (error) { bound = false; }
}

widget.onSettings(function () {
  render();
  var current = JSON.stringify(configFromSettings());
  if (current === applied) { return; }
  applied = current;
  host.call(CALL, "configure", configFromSettings()).then(apply, fail);
});

widget.onVisible(function () { bind(); refresh(); });
widget.onAction(function (name) {
  var state = latest && latest.runState;
  if (name === "toggle") {
    if (state === "running") { name = "pause"; }
    else if (state === "paused") { name = "resume"; }
    else if (!latest || latest.phase === "focus") { name = "start"; }
    else { name = "resume"; }
  }
  if (name === "start") { host.call(CALL, "start", {}).then(apply, fail); }
  else if (name === "pause") { host.call(CALL, "pause", {}).then(apply, fail); }
  else if (name === "resume") { host.call(CALL, "resume", {}).then(apply, fail); }
  else if (name === "skip") { host.call(CALL, "skip", {}).then(apply, fail); }
  else if (name === "reset") { host.call(CALL, "reset", {}).then(apply, fail); }
});

bind();
refresh();
// The ring and the clock text follow the service's end time between its change events.
widget.every(2, function () { if (latest && latest.runState === "running") { render(); } });
widget.every(60, refresh);
