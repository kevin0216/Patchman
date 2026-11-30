#!/usr/bin/env python3
"""make-player.py OUT_DIR: deterministic synthetic inputs for the qjs tests.

player.js   a stand-in for a "prepared player" as netplayd keeps it (yt-dlp ejs output: code run as the
            body of function(_result) that sets _result.n and _result.sig), with YouTube-style n and sig
            transforms (array rotations, swaps, splices, a 64-letter alphabet walk with a switch) and
            ~1.5 MB of filler code (functions, closures, regexps, switch tables, numbers) so that the
            compile and bytecode steps have real work, as YouTube's 3.6 MB player gives them.
compile.js  netplayd's compile script (jsc.rs compile()), paths substituted
solve.js    netplayd's solve script (jsc.rs solve()), with fixed challenges
ejs.js      the solver scripts as solver_script() joins them, then jsc({type:"preprocessed", ...}) on
            player.js, as the pairing page's worker runs them, plus meriyah.parse + astring.generate of
            the solver library itself (the parse/generate work the "player" step does)
"""
import json, random, sys, pathlib
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
rnd = random.Random(20261130)
A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

n_fn = r'''
var Wq = function (a) {
  var b = String.prototype.split.call(a, ""), c = [
    -1458796534, "push", 1189349337, function (d, e) { e = (e % d.length + d.length) % d.length; d.splice(-e).reverse().forEach(function (f) { d.unshift(f) }) },
    null, "reverse", -305718233, function (d, e) { e = (e % d.length + d.length) % d.length; var f = d[0]; d[0] = d[e]; d[e] = f },
    b, function (d) { d.reverse() }, 1729, function (d, e) { d.push(e) },
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_",
    function (d, e) { for (var f = 64, h = [], l = 0; l < f; l++) h.push(String.fromCharCode(l < 26 ? 65 + l : l < 52 ? 71 + l : l < 62 ? l - 4 : l == 62 ? 45 : 95));
      d.forEach(function (m, n, p) { this.push(p[n] = h[(h.indexOf(m) - h.indexOf(this[n]) + n - 32 + f--) % h.length]) }, e.split("")) },
    function (d, e) { e = (e % d.length + d.length) % d.length; d.splice(e, 1) },
    -1029384756, 314159265, "kXq9zZ_aP-"
  ];
  c[4] = c;
  try {
    c[3](c[8], 17); c[9](c[8]); c[7](c[8], c[0]); c[13](c[8], c[17]); c[3](c[8], c[2]);
    c[7](c[8], 61); c[14](c[8], c[6] % 7); c[9](c[8]); c[13](c[8], "Zq0-_9xY"); c[3](c[8], c[15]);
    c[7](c[8], c[16]); c[11](c[4], c[10]); c[3](c[8], c[10]); c[9](c[8]);
    for (var i = 0; i < 24; i++) { switch ((i * 7 + c[8].length) % 5) {
      case 0: c[3](c[8], i * 31 - c[10]); break;
      case 1: c[7](c[8], i ^ 0x5a5a); break;
      case 2: c[9](c[8]); break;
      case 3: c[13](c[8], c[17].slice(i % 5) + i); break;
      default: c[8].push(c[12].charAt((i * 13 + 7) & 63)); c[14](c[8], i * 3); } }
  } catch (z) { return "enhanced_except_" + a }
  return b.join("")
};
var Xy = {
  Fh: function (a, b) { a.splice(0, b) },
  Rr: function (a) { a.reverse() },
  Sw: function (a, b) { var c = a[0]; a[0] = a[b % a.length]; a[b % a.length] = c }
};
var Yz = function (a) { a = a.split(""); Xy.Sw(a, 3); Xy.Rr(a, 31); Xy.Fh(a, 2); Xy.Sw(a, 45); Xy.Rr(a, 9); Xy.Sw(a, 62); Xy.Fh(a, 1); return a.join("") };
_result.n = Wq;
_result.sig = Yz;
var signatureTimestamp = 20412;
'''

filler = []
for i in range(9000):
    k = rnd.randrange(6)
    a, b, c = rnd.randrange(1, 10**6), rnd.randrange(1, 997), rnd.randrange(2, 64)
    if k == 0:
        filler.append(f'var f{i} = function (x, y) {{ var s = 0; for (var j = 0; j < (y | 0) % {c}; j++) s = (s * 31 + x.charCodeAt(j % x.length) + {a}) | 0; return s ^ {b}; }};')
    elif k == 1:
        filler.append(f'var r{i} = /[a-z]{{{b % 5 + 1}}}(\\d+)?-{i}$/i; function g{i}(t) {{ var m = r{i}.exec(t); return m ? m[0].length * {c} : -{b}; }}')
    elif k == 2:
        cases = " ".join(f'case {j}: return "{A[(i + j) % 64]}{A[(j * 7) % 64]}" + v;' for j in range(c % 9 + 2))
        filler.append(f'function h{i}(v) {{ switch (v % {c % 9 + 2}) {{ {cases} default: return null; }} }}')
    elif k == 3:
        filler.append(f'var o{i} = {{ a: {a}, b: "{A[i % 64] * (b % 11 + 1)}", c: [{a % 97}, {b}, {c}, {a / 7.0!r}], d: function () {{ return this.a * {c} + this.c.length; }} }};')
    elif k == 4:
        filler.append(f'var q{i} = (function () {{ var cnt = {b}; return {{ inc: function () {{ return cnt += {c}; }}, get: function () {{ return cnt; }} }}; }})();')
    else:
        filler.append(f'var t{i} = new Uint8Array([{",".join(str(rnd.randrange(256)) for _ in range(24))}]); var u{i} = Math.round(Math.sin({a}) * {b} * 1000) / 1000;')
player = "/* synthetic prepared player for the qjs tests; not YouTube code */\n" + "\n".join(filler[:4500]) + n_fn + "\n".join(filler[4500:]) + "\n"
(out / "player.js").write_text(player)

compile_js = ('var fn = std.evalScript("var _result = {n: null, sig: null};\\n(function (_result) {\\n" + std.loadFile("/w/player.js") + "\\n})(_result);\\n", {compile_only: true});\n'
              'var ab = bjson.write(fn, bjson.WRITE_OBJ_BYTECODE | bjson.WRITE_OBJ_STRIP_SOURCE | bjson.WRITE_OBJ_STRIP_DEBUG);\n'
              'var f = std.open("/w/player.qbc.tmp", "wb"); f.write(ab, 0, ab.byteLength); f.close();\n'
              'console.log(ab.byteLength);\n')
(out / "compile.js").write_text(compile_js)

ns = ["".join(rnd.choice(A) for _ in range(rnd.choice([11, 15, 16, 19]))) for _ in range(40)]
sigs = ["".join(rnd.choice(A) for _ in range(rnd.choice([80, 92, 104]))) for _ in range(12)]
solve_js = ('var f = std.open("/w/player.qbc", "rb"); f.seek(0, std.SEEK_END); var len = f.tell(); f.seek(0, std.SEEK_SET);\n'
            'var ab = new ArrayBuffer(len); f.read(ab, 0, len); f.close();\n'
            'var fn = bjson.read(ab, 0, len, bjson.READ_OBJ_BYTECODE); ab = null;\n'
            'std.evalScript(fn, {eval_function: true}); fn = null;\n'
            'var out = {n: {}, sig: {}, error: null};\n'
            '[["n", ' + json.dumps(ns, separators=(",", ":")) + '], ["sig", ' + json.dumps(sigs, separators=(",", ":")) + ']].forEach(function (r) {\n'
            'r[1].forEach(function (c) {\n'
            'try { if (typeof _result[r[0]] !== "function") throw "no " + r[0] + " function"; out[r[0]][c] = String(_result[r[0]](c)); }\n'
            'catch (e) { out.error = String(e).slice(0, 160); }\n'
            '});\n'
            '});\n'
            'console.log(JSON.stringify(out));\n')
(out / "solve.js").write_text(solve_js)

ejs_tail = ('var input = {type: "preprocessed", preprocessed_player: std.loadFile("/w/player.js"), requests: [{type: "n", challenges: ' + json.dumps(ns[:20]) + '}, {type: "sig", challenges: ' + json.dumps(sigs[:6]) + '}, {type: "x", challenges: []}]};\n'
            'console.log(JSON.stringify(jsc(input)));\n'
            'var libsrc = std.loadFile("/solver/yt.solver.lib.min.js");\n'
            'var t0 = Date.now(); var ast = meriyah.parse(libsrc, {ranges: false, next: true}); var gen = astring.generate(ast);\n'
            'var h = 0; for (var i = 0; i < gen.length; i++) h = (Math.imul(h, 31) + gen.charCodeAt(i)) | 0;\n'
            'console.log("ast nodes body", ast.body.length, "generated", gen.length, "hash", h);\n'
            'var ast2 = meriyah.parse(gen, {next: true}); console.log("roundtrip", astring.generate(ast2) === gen);\n')
(out / "ejs-tail.js").write_text(ejs_tail)
print("player.js", len(player), "bytes;", len(ns), "n and", len(sigs), "sig challenges")
