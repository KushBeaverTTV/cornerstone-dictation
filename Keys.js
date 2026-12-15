// Push-to-talk key names. The names match the ones the omarchy-dictation-cornerstone
// helper (cornerstone-desktop) accepts for `key`, and these are the labels people see.
var LABELS = { "right-alt": "Right Alt", "right-ctrl": "Right Ctrl", "right-super": "Right Super" }

function label(name) {
  return Object.prototype.hasOwnProperty.call(LABELS, name) ? LABELS[name] : LABELS["right-alt"]
}

if (typeof module !== "undefined") module.exports = { label: label }
