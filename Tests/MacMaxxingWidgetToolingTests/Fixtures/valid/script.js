// Shows the time from the test.clock capability.
function refresh() {
  return host.call("test.clock", "now", {}).then(function (result) {
    widget.setState({ primaryText: result.text });
  }, function () {});
}

widget.onVisible(refresh);
widget.every(60, refresh);
