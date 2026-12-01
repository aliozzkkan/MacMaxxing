// Password Generator: asks the pure `dev.tools` functions for a password or passphrase and shapes the
// result into view state. The secret lives only in this script's memory and the live view state: it is
// never written to settings or storage and never logged. Copying is concealed, so clipboard managers
// skip it, and the clipboard can be cleared again after a delay if nothing else replaced it.
var CALL = "dev.tools";
var MODES = ["password", "passphrase"];
var SEPARATORS = { dash: "-", dot: ".", underscore: "_", space: " " };
var CLEAR = { off: 0, s30: 30, s60: 60, s90: 90 };
var ERRORS = ["noCharset"];
var result = null;
var sequence = 0;
var copiedTicks = 0;

function setting(name, fallback) {
  var value = widget.settings[name];
  return value === undefined || value === null || value === "" ? fallback : value;
}

function flag(name, fallback) {
  var value = widget.settings[name];
  return typeof value === "boolean" ? value : fallback;
}

function clampInt(value, low, high, fallback) {
  var number = Number(value);
  if (!isFinite(number)) { return fallback; }
  return Math.max(low, Math.min(high, Math.round(number)));
}

function mode() { var value = String(setting("mode", "password")); return MODES.indexOf(value) >= 0 ? value : "password"; }
function lengthSetting() { return clampInt(setting("length", 20), 4, 128, 20); }
function wordsSetting() { return clampInt(setting("words", 5), 3, 10, 5); }
function separator() { var key = String(setting("separator", "dash")); return SEPARATORS.hasOwnProperty(key) ? SEPARATORS[key] : "-"; }
function clearSeconds() { var key = String(setting("clearAfter", "s60")); return CLEAR.hasOwnProperty(key) ? CLEAR[key] : 60; }

function request() {
  if (mode() === "passphrase") {
    return { method: "passphrase", args: { words: wordsSetting(), separator: separator(), capitalize: flag("capitalize", false), includeNumber: flag("includeNumber", false) } };
  }
  return {
    method: "password",
    args: {
      length: lengthSetting(), upper: flag("upper", true), lower: flag("lower", true), digits: flag("digits", true),
      symbols: flag("symbols", true), excludeAmbiguous: flag("excludeAmbiguous", false), count: 1
    }
  };
}

// The secret broken into fixed-width lines inside a code fence (monospaced), cut after `maxLines`.
function block(text, width, maxLines) {
  if (!text) { return ""; }
  var lines = [];
  for (var index = 0; index < text.length && lines.length < maxLines; index += width) { lines.push(text.slice(index, index + width)); }
  var cut = lines.length * width < text.length;
  if (cut) { lines[lines.length - 1] += "…"; }
  return "```\n" + lines.join("\n") + "\n```";
}

function render() {
  var failed = !!(result && result.ok === false);
  var code = failed ? String(result.error || "") : "";
  var known = ERRORS.indexOf(code) >= 0;
  var secret = result && result.ok ? String(result.output || "").split("\n")[0] : "";
  var bits = result && result.ok ? Number(result.entropyBits) || 0 : 0;
  var strength = result && result.ok ? String(result.strength || "") : "";
  var passphrase = mode() === "passphrase";
  var state = {
    isPassword: !passphrase,
    isPassphrase: passphrase,
    hasOutput: secret.length > 0,
    waiting: !failed && secret.length === 0,
    hasError: failed,
    errGeneric: failed && !known,
    secret: secret,
    secretShort: secret.length > 24 ? secret.slice(0, 23) + "…" : secret,
    mdNarrow: block(secret, 16, 3),
    mdWide: block(secret, 32, 3),
    mdFull: block(secret, 40, 4),
    entropy: bits > 0 ? String(Math.round(bits)) : "0",
    strengthPercent: Math.min(100, Math.round(bits / 128 * 100)),
    isWeak: strength === "weak",
    isFair: strength === "fair",
    isStrong: strength === "strong",
    isVeryStrong: strength === "veryStrong",
    lengthValue: String(lengthSetting()),
    wordsValue: String(wordsSetting()),
    copied: copiedTicks > 0,
    notCopied: copiedTicks === 0,
    canCopy: secret.length > 0
  };
  ERRORS.forEach(function (name) { state["err_" + name] = failed && code === name; });
  widget.setState(state);
}

// Generates a fresh secret; resolves with it (or "") so callers can copy it right away.
function generate() {
  var ticket = ++sequence;
  var wanted = request();
  return host.call(CALL, wanted.method, wanted.args).then(function (response) {
    if (ticket !== sequence) { return ""; }
    result = response && typeof response === "object" ? response : null;
    copiedTicks = 0;
    render();
    return result && result.ok ? String(result.output || "").split("\n")[0] : "";
  }, function () {
    if (ticket !== sequence) { return ""; }
    result = { ok: false, error: "generic" };
    render();
    return "";
  });
}

function copySecret(text) {
  if (!text) { return; }
  host.call(CALL, "copy", { text: text, concealed: true, clearAfter: clearSeconds() }).then(function () { copiedTicks = 2; render(); }, function () {});
}

widget.onSettings(function () { generate(); });
widget.onVisible(function () { if (!result) { generate(); } });

widget.onAction(function (name) {
  if (name === "regenerate") {
    generate();
  } else if (name === "copy") {
    copySecret(result && result.ok ? String(result.output || "").split("\n")[0] : "");
  } else if (name === "copyNew") {
    generate().then(copySecret);
  }
});

generate();
widget.every(2, function () { if (copiedTicks > 0) { copiedTicks -= 1; render(); } });
