// math.js: Math.* (musl's libm underneath), Date arithmetic, number<->string and the ** operator on a
// fixed pseudo-random set of doubles; one line per function with every result's bits, so old and new
// qjs can be compared bit for bit.
var s0 = 0x9e3779b9 | 0, s1 = 0x7f4a7c15 | 0;
function rnd32() { var t = s0 ^ (s0 << 11); s0 = s1; s1 = (s1 ^ (s1 >>> 19)) ^ (t ^ (t >>> 8)); return s1 >>> 0; }
var f64 = new Float64Array(1), u32 = new Uint32Array(f64.buffer);
function bits(x) { f64[0] = x; return ("0000000" + u32[1].toString(16)).slice(-8) + ("0000000" + u32[0].toString(16)).slice(-8); }
function rdouble(lo, hi) { // random double with a random exponent between 2^lo and 2^hi, random sign if lo < 0 flag
  u32[0] = rnd32(); u32[1] = (rnd32() & 0x000fffff) | ((1023 + lo + (rnd32() % (hi - lo + 1))) << 20); return f64[0];
}
var N = 4000, sets = { pos: [], any: [], small: [], unit: [], big: [] };
for (var i = 0; i < N; i++) {
  sets.pos.push(rdouble(-60, 60));
  sets.any.push((rnd32() & 1 ? -1 : 1) * rdouble(-30, 30));
  sets.small.push((rnd32() & 1 ? -1 : 1) * rdouble(-20, 4));
  sets.unit.push((rnd32() & 1 ? -1 : 1) * rdouble(-30, -1));
  sets.big.push((rnd32() & 1 ? -1 : 1) * rdouble(0, 700));
}
var fns = [
  ["log", Math.log, "pos"], ["log2", Math.log2, "pos"], ["log10", Math.log10, "pos"], ["log1p", Math.log1p, "pos"],
  ["exp", Math.exp, "small"], ["expm1", Math.expm1, "small"], ["sin", Math.sin, "any"], ["cos", Math.cos, "any"],
  ["tan", Math.tan, "any"], ["sin-big", Math.sin, "big"], ["atan", Math.atan, "any"], ["asin", Math.asin, "unit"],
  ["acos", Math.acos, "unit"], ["sinh", Math.sinh, "small"], ["cosh", Math.cosh, "small"], ["tanh", Math.tanh, "small"],
  ["asinh", Math.asinh, "any"], ["acosh", function (x) { return Math.acosh(1 + Math.abs(x)); }, "any"],
  ["atanh", Math.atanh, "unit"], ["cbrt", Math.cbrt, "any"], ["sqrt", Math.sqrt, "pos"],
  ["pow", function (x, i) { return Math.pow(Math.abs(x), sets.small[i]); }, "pos"],
  ["**", function (x, i) { return Math.abs(sets.any[i]) ** (sets.small[i] / 3); }, "pos"],
  ["atan2", function (x, i) { return Math.atan2(x, sets.any[(i * 7) % N]); }, "any"],
  ["hypot", function (x, i) { return Math.hypot(x, sets.any[(i * 3) % N], sets.small[i]); }, "any"],
  ["fround", Math.fround, "any"], ["mul-add", function (x, i) { return x * sets.any[(i * 5) % N] + sets.small[i]; }, "any"],
  ["date", function (x, i) { return Date.UTC(1900 + (i % 300), i % 12, 1 + i % 28, i % 24, i % 60, (i * 7) % 60, (i * 37) % 1000); }, "any"],
  ["date-parse", function (x, i) { return new Date(sets.pos[i] * 1e3).getTime() + Date.parse(new Date(Math.abs(x) * 1e9 % 8e15).toISOString()); }, "any"],
];
fns.forEach(function (f) {
  var out = [], set = sets[f[2]];
  for (var i = 0; i < N; i++) out.push(bits(f[1](set[i], i)));
  console.log(f[0] + " " + out.join(""));
});
var strs = [];
for (var i = 0; i < N; i++) { var x = sets.any[i]; strs.push(String(x), x.toFixed(i % 20), x.toPrecision(1 + i % 21), x.toExponential(i % 20), parseFloat(String(x * 1e-5)).toString(36)); }
console.log("tostring " + strs.join(","));
