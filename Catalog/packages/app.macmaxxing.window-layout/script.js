// Window Layout: asks `window.layout` to snap the focused window of the app the user was working in.
// The app owns Accessibility, the window geometry and the remembered original size; this script only
// forwards the chosen layout, mirrors the status and shows a short result.
var CALL = "window.layout";
var SYMBOLS = {
  leftHalf: "rectangle.lefthalf.filled", rightHalf: "rectangle.righthalf.filled",
  topHalf: "rectangle.tophalf.filled", bottomHalf: "rectangle.bottomhalf.filled",
  topLeftQuarter: "rectangle.inset.topleft.filled", topRightQuarter: "rectangle.inset.topright.filled",
  bottomLeftQuarter: "rectangle.inset.bottomleft.filled", bottomRightQuarter: "rectangle.inset.bottomright.filled",
  leftThird: "rectangle.leadingthird.inset.filled", centerThird: "rectangle.center.inset.filled",
  rightThird: "rectangle.trailingthird.inset.filled",
  leftTwoThirds: "rectangle.leadinghalf.inset.filled", rightTwoThirds: "rectangle.trailinghalf.inset.filled",
  maximize: "arrow.up.left.and.arrow.down.right", center: "plus.rectangle", restore: "arrow.uturn.backward",
  nextDisplay: "rectangle.righthalf.inset.filled.arrow.right",
  previousDisplay: "rectangle.lefthalf.inset.filled.arrow.left"
};
var latest = null;
var titles = {};
var bound = false;
var feedback = "";
var feedbackUntil = 0;

function gapSetting() {
  var gap = Number((widget.settings || {}).gap);
  return isFinite(gap) ? gap : 0;
}
var appliedGap = gapSetting();

function favorite() {
  var id = (widget.settings || {}).favoriteAction;
  return SYMBOLS[id] ? id : "maximize";
}

function render() {
  var d = latest || {};
  var needs = !!latest && d.trusted !== true;
  var ready = !needs;
  var app = typeof d.targetApp === "string" ? d.targetApp : "";
  var fav = favorite();
  var fb = Date.now() < feedbackUntil ? feedback : "";
  widget.setState({
    ready: ready,
    needsAccess: needs,
    appName: app,
    favSymbol: SYMBOLS[fav],
    favTitle: titles[fav] || "",
    captionFav: ready && fb === "",
    lineApp: ready && fb === "" && app !== "",
    lineNoApp: ready && fb === "" && app === "",
    lineDone: ready && fb === "done",
    lineNoWindow: ready && fb === "noWindow",
    lineNotResizable: ready && fb === "notResizable"
  });
}

function apply(status) { if (status && typeof status === "object") { latest = status; } render(); }
function fail(error) { console.log("window.layout failed: " + (error && error.message)); }
function refresh() { return host.call(CALL, "status", {}).then(apply, fail); }

function bind() {
  if (bound) { return; }
  bound = true;
  try { host.on(CALL, "changed", apply); } catch (error) { bound = false; }
}

function loadTitles() {
  host.call(CALL, "actions", {}).then(function (payload) {
    var list = payload && Array.isArray(payload.actions) ? payload.actions : [];
    for (var i = 0; i < list.length; i++) { titles[list[i].id] = list[i].shortTitle; }
    render();
  }, fail);
}

function finished(reply) {
  if (reply && reply.status) { latest = reply.status; }
  var result = reply && reply.result;
  feedback = result === "done" || result === "noWindow" || result === "notResizable" ? result : "";
  feedbackUntil = feedback === "" ? 0 : Date.now() + 2500;
  render();
}

widget.onSettings(function () {
  render();
  var gap = gapSetting();
  if (gap === appliedGap) { return; }
  appliedGap = gap;
  host.call(CALL, "configure", { gap: gap }).then(apply, fail);
});

widget.onVisible(function () { bind(); refresh(); });
widget.onAction(function (name) {
  if (name === "access") {
    host.call(CALL, "requestAccess", {}).then(apply, fail);
    return;
  }
  var id = name === "fav" ? favorite() : (name.indexOf("do:") === 0 ? name.slice(3) : "");
  if (!SYMBOLS[id]) { return; }
  host.call(CALL, "perform", { action: id }).then(finished, fail);
});

bind();
refresh();
loadTitles();
// The result line clears itself; permission changes made in System Settings show up on the next refresh.
widget.every(1, function () { if (feedbackUntil > 0 && Date.now() >= feedbackUntil) { feedbackUntil = 0; render(); } });
widget.every(10, refresh);
