// Camera — the studio window stays in the host; this card shows the permission and opens it.
var latest = { permission: "notDetermined", recording: false };
var failed = false;

function render() {
  widget.setState({
    permission: latest.permission,
    isAuthorized: latest.permission === "authorized",
    isUndecided: latest.permission === "notDetermined",
    isDenied: latest.permission === "denied",
    isRecording: latest.recording === true,
    hasError: failed,
    canRecord: latest.permission === "authorized" && latest.recording !== true
  });
}

function refresh() {
  return host.call("camera.studio", "status", {}).then(function (status) {
    latest = status;
    render();
  }, function () {});
}

host.on("camera.studio", "changed", function (status) {
  latest = status;
  render();
});

widget.onVisible(refresh);

function run(call) {
  failed = false;
  host.call("camera.studio", call, {}).then(function () {
    return refresh();
  }, function (error) {
    failed = true;
    render();
    console.log("camera." + call + " failed: " + error.message);
  });
}

widget.onAction(function (name) {
  if (name === "primary") {
    // The system prompt can take longer than the user-action window, so asking and opening are two taps.
    run(latest.permission === "notDetermined" ? "requestAccess" : "openStudio");
  } else if (name === "settings") {
    run("openPrivacySettings");
  } else if (name === "record") {
    run("startRecording");
  }
});

render();
refresh();
