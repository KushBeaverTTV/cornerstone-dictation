// Unit tests for the plain-JavaScript helpers used by the dictation widget.
const assert = require("assert")
const Keys = require("../Keys.js")

assert.strictEqual(Keys.label("right-alt"), "Right Alt")
assert.strictEqual(Keys.label("right-ctrl"), "Right Ctrl")
assert.strictEqual(Keys.label("right-super"), "Right Super")
assert.strictEqual(Keys.label("bogus"), "Right Alt")
assert.strictEqual(Keys.label("constructor"), "Right Alt")

console.log("PASS cornerstone.panel key label tests")
