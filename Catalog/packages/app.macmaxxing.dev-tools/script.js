// Developer Tools: shapes the results of the pure `dev.tools` functions into view state. Nothing is
// fetched or sent anywhere; the clipboard is only touched by the explicit "paste" and "copy" actions.
var CALL = "dev.tools";
var TOOLS = ["base64", "json", "hash", "jwt", "url", "uuid", "time", "qr", "case"];
var ERRORS = ["tooLarge", "invalidBase64", "notText", "invalidJSON", "invalidJWT", "invalidURL", "invalidTime", "qrTooLong"];
var input = "";
var result = null;
var sequence = 0;
var favourite = "";
var copiedTicks = 0;
var pasteFailed = false;

function setting(name, fallback) {
  var value = widget.settings[name];
  return value === undefined || value === null || value === "" ? fallback : value;
}

function currentTool() {
  var tool = String(setting("tool", "json"));
  return TOOLS.indexOf(tool) >= 0 ? tool : "json";
}

function favouriteTool() { return setting("favourite", "uuid") === "time" ? "time" : "uuid"; }

// The method and arguments for the picked tool, or null while it still needs input.
function request(tool) {
  var text = input;
  if (tool === "base64") {
    return setting("base64Mode", "encode") === "decode"
      ? { method: "base64Decode", args: { input: text } }
      : { method: "base64Encode", args: { input: text, urlSafe: widget.settings.base64UrlSafe === true } };
  }
  if (tool === "json") { return { method: "jsonFormat", args: { input: text, minify: setting("jsonMode", "pretty") === "minify" } }; }
  if (tool === "hash") { return { method: "hash", args: { input: text, algorithm: setting("hashAlgorithm", "sha256") } }; }
  if (tool === "jwt") { return { method: "jwtDecode", args: { input: text } }; }
  if (tool === "url") { return { method: setting("urlMode", "encode") === "decode" ? "urlDecode" : "urlEncode", args: { input: text } }; }
  if (tool === "uuid") { return { method: "uuid", args: { uppercase: widget.settings.uuidUpper === true } }; }
  if (tool === "time") { return { method: "timestamp", args: { input: text } }; }
  if (tool === "qr") { return { method: "qr", args: { input: text } }; }
  return { method: "caseConvert", args: { input: text, style: setting("caseStyle", "snake") } };
}

function needsInput(tool) { return tool !== "uuid"; }

function fence(text) {
  var longest = 2;
  var runs = String(text).match(/`+/g) || [];
  runs.forEach(function (run) { if (run.length > longest) { longest = run.length; } });
  var mark = new Array(longest + 2).join("`");
  return mark + "\n" + text + "\n" + mark;
}

function firstLine(text) { return String(text || "").split("\n")[0].slice(0, 160); }

function render() {
  var tool = currentTool();
  var out = result && result.ok ? String(result.output || "") : "";
  var failed = !!(result && result.ok === false);
  var code = failed ? String(result.error || "") : "";
  var known = ERRORS.indexOf(code) >= 0;
  var times = (result && result.ok && result.times) || [];
  var state = {
    isBase64: tool === "base64", isJson: tool === "json", isHash: tool === "hash", isJwt: tool === "jwt",
    isUrl: tool === "url", isUuid: tool === "uuid", isTime: tool === "time", isQr: tool === "qr", isCase: tool === "case", notQr: tool !== "qr",
    needsInput: needsInput(tool),
    inputText: input,
    hasInput: input.length > 0,
    waiting: needsInput(tool) && tool !== "time" && input.length === 0,
    hasOutput: !!(result && result.ok) && (out.length > 0 || tool === "qr"),
    hasError: failed || pasteFailed,
    errLine: failed && result.line ? result.line : 0,
    errCol: failed && result.column ? result.column : 0,
    errGeneric: pasteFailed || (failed && !known),
    output: out.slice(0, 6000),
    outputLine: firstLine(out),
    outputMd: out ? fence(out.slice(0, 1800)) : "",
    qrHandle: tool === "qr" && result && result.ok ? String(result.handle || "") : "",
    hasQr: tool === "qr" && !!(result && result.ok && result.handle),
    jwtTimes: times.map(function (entry) { return { id: entry.name, title: entry.name, detail: entry.iso }; }),
    jwtExpired: tool === "jwt" && !!(result && result.ok && result.expired === true),
    jwtActive: tool === "jwt" && !!(result && result.ok && result.expired === false),
    timeLocal: result && result.ok && tool === "time" ? String(result.local || "") : "",
    timeUtc: result && result.ok && tool === "time" ? String(result.utc || "") : "",
    timeEpoch: result && result.ok && tool === "time" ? String(result.epoch) : "",
    timeEpochMs: result && result.ok && tool === "time" ? String(result.epochMs) : "",
    caseCamel: result && result.ok && tool === "case" ? String(result.camel || "") : "",
    caseSnake: result && result.ok && tool === "case" ? String(result.snake || "") : "",
    caseKebab: result && result.ok && tool === "case" ? String(result.kebab || "") : "",
    favIsUuid: favouriteTool() === "uuid",
    favIsTime: favouriteTool() === "time",
    favValue: favourite,
    favShort: favourite.length > 12 ? favourite.slice(0, 8) : favourite,
    copied: copiedTicks > 0,
    notCopied: copiedTicks === 0,
    canCopy: !!(result && result.ok && out.length > 0)
  };
  ERRORS.forEach(function (name) { state["err_" + name] = failed && code === name; });
  widget.setState(state);
}

function run() {
  var tool = currentTool();
  var ticket = ++sequence;
  pasteFailed = false;
  if (needsInput(tool) && tool !== "time" && input.length === 0) { result = null; render(); return; }
  var wanted = request(tool);
  host.call(CALL, wanted.method, wanted.args).then(function (response) {
    if (ticket !== sequence) { return; }
    result = response && typeof response === "object" ? response : null;
    render();
  }, function () {
    if (ticket !== sequence) { return; }
    result = { ok: false, error: "generic" };
    render();
  });
}

function makeFavourite() {
  var call = favouriteTool() === "time"
    ? host.call(CALL, "timestamp", { input: "" }).then(function (response) { return String(response.epoch); })
    : host.call(CALL, "uuid", { uppercase: widget.settings.uuidUpper === true }).then(function (response) { return String(response.output); });
  return call.then(function (value) { favourite = value; render(); return value; }, function () { return ""; });
}

function copyText(text) {
  if (!text) { return; }
  host.call(CALL, "copy", { text: text }).then(function () { copiedTicks = 2; render(); }, function () {});
}

widget.onSettings(function () { makeFavourite(); run(); });
widget.onVisible(function () { if (!favourite) { makeFavourite(); } run(); });

widget.onAction(function (name, payload) {
  if (name === "input") {
    input = typeof payload === "string" ? payload.slice(0, 262144) : "";
    run();
  } else if (name === "paste") {
    host.call(CALL, "paste", {}).then(function (response) {
      if (response && response.ok && typeof response.text === "string") { input = response.text; run(); }
      else { pasteFailed = true; render(); }
    }, function () { pasteFailed = true; render(); });
  } else if (name === "copy") {
    copyText(result && result.ok ? String(result.output || "") : "");
  } else if (name === "regenerate") {
    run();
  } else if (name === "favNew") {
    makeFavourite();
  } else if (name === "favCopy") {
    makeFavourite().then(copyText);
  }
});

makeFavourite();
run();
widget.every(2, function () { if (copiedTicks > 0) { copiedTicks -= 1; render(); } });
