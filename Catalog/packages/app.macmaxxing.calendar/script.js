// Calendar — turns `calendar.events` into view state. The host draws everything.
var latest = null;

function pad(number) { return number < 10 ? "0" + number : "" + number; }

function startLabel(event) {
  return String(event.timeRange || "").split(" \u2013 ")[0];
}

function endOfToday() {
  var day = new Date();
  day.setHours(24, 0, 0, 0);
  return day.getTime() / 1000;
}

// "09:30" today, "Yarın 00:30" once the start is past midnight.
function dayStartLabel(event, tomorrowStart) {
  var label = startLabel(event);
  return event.start >= tomorrowStart ? "Yar\u0131n " + label : label;
}

// Join is offered from 10 minutes before the start until the event ends.
function canJoinEvent(event, now) {
  return !!event && !!event.meetingURL && now >= event.start - 600 && now < event.end;
}

// Share (0-100) of each of the next 12 hours that events occupy.
function busyChart(events, now) {
  var first = new Date(now * 1000);
  first.setMinutes(0, 0, 0);
  var begin = first.getTime() / 1000;
  var slots = [];
  for (var hour = 0; hour < 12; hour++) {
    var from = begin + hour * 3600;
    var to = from + 3600;
    var busy = 0;
    events.forEach(function (event) {
      busy += Math.max(0, Math.min(to, event.end) - Math.max(from, event.start));
    });
    slots.push({
      label: pad(new Date(from * 1000).getHours()) + ":00",
      value: Math.min(100, Math.round(busy / 36))
    });
  }
  return slots;
}

function render() {
  if (!latest) { return; }
  var now = Date.now() / 1000;
  var limit = widget.settings.maximumRows || 6;
  var events = latest.events || [];
  var tomorrowStart = endOfToday();
  var ok = latest.status === "ok";
  // The fetched window covers 24 hours, so late in the day the next event may start after midnight.
  var upcoming = events.filter(function (event) { return event.end > now; });
  var next = upcoming[0];
  var todayCount = upcoming.filter(function (event) { return event.start < tomorrowStart; }).length;
  widget.setState({
    isReady: ok && !!next,
    isEmpty: ok && !next,
    needsAccess: latest.status === "needsAccess",
    isDenied: latest.status === "denied",
    loadFailed: false,
    summary: next ? next.title : "",
    caption: next ? (next.start >= tomorrowStart ? "Yar\u0131n " : "") + next.timeRange : "",
    count: todayCount,
    canJoin: ok && canJoinEvent(next, now),
    rows: upcoming.slice(0, limit).map(function (event) {
      return { title: event.title, value: dayStartLabel(event, tomorrowStart) };
    }),
    busyChart: busyChart(events, now)
  });
}

// While the dashboard is hidden the host stops the capability and calls fail; the card keeps
// its last state and the next call after the panel opens refreshes it. With nothing loaded yet,
// the failure is shown (`loadFailed`) instead of an empty card.
function refresh() {
  return host.call("calendar.events", "upcoming", { hours: 24, includeEnded: true }).then(function (result) {
    latest = result;
    render();
  }, function () {
    if (!latest) {
      widget.setState({
        isReady: false, isEmpty: false, needsAccess: false, isDenied: false, loadFailed: true,
        summary: "", caption: "", count: 0, canJoin: false, rows: [], busyChart: busyChart([], Date.now() / 1000)
      });
    }
  });
}

function nextEvent() {
  var now = Date.now() / 1000;
  var events = (latest && latest.events) || [];
  return events.filter(function (event) { return event.end > now; })[0];
}

widget.onSettings(render);
widget.onVisible(refresh);
widget.onAction(function (name) {
  if (name === "requestAccess") {
    host.call("calendar.events", "requestAccess", {}).then(refresh, function () {});
  } else if (name === "openSettings") {
    host.call("calendar.events", "openPrivacySettings", {}).then(function () {}, function () {});
  } else if (name === "join") {
    var next = nextEvent();
    if (next && next.meetingURL) {
      host.call("calendar.events", "join", { id: next.id }).then(function () {}, function () {});
    }
  }
});

// The capability reports calendar store changes; the poll below is only a safety net.
try { host.on("calendar.events", "changed", refresh); } catch (error) {}

refresh();
widget.every(widget.settings.refreshIntervalSeconds || 60, refresh);
widget.every(30, render);
