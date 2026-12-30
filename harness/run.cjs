// Differential conformance test: random API-call traces run against a WebMCP implementation,
// compared call by call with what the Lean model (the oracle) says the spec requires.
//
//   node harness/run.cjs <target> [traces=300] [seed=1] [options]       live, needs the oracle
//   node harness/run.cjs <target> --replay <corpus.json> [options]       no Lean needed
//   node harness/run.cjs --record <corpus.json> [traces] [seed]          write a corpus
//
// <target> is one of:
//   polyfill:<path to dist/polyfill.js>   the polyfill, injected into Playwright's Chromium
//   chromium                              Chromium's native WebMCP (Blink feature flag)
//   chromium:<path to chrome binary>      the same, for another Chromium build
//
// options:
//   --results <file.json>        also write the run as machine-readable results (results/README.md)
//   --expectations <file.json>   expected divergences to use instead of expectations/<family>.json
//   --no-expectations            treat every divergence as unexpected
//
// A divergence an expectation describes (expectations/README.md) is counted under its id and the
// trace carries on; any other divergence ends the trace. The exit code is non-zero only if some
// trace had an unexpected divergence.
const { chromium } = require("playwright");
const { spawn, execFileSync } = require("node:child_process");
const fs = require("node:fs");
const http = require("node:http");
const path = require("node:path");
const readline = require("node:readline");

const root = path.join(__dirname, "..");
const specSha = JSON.parse(fs.readFileSync(path.join(root, "spec", "anchors.json"), "utf8")).spec;

const opts = { replay: null, record: null, results: null, expectations: null, noExpectations: false };
const positional = [];
for (let a = process.argv.slice(2); a.length; ) {
  const x = a.shift();
  if (x === "--no-expectations") opts.noExpectations = true;
  else if (/^--(replay|record|results|expectations)$/.test(x)) {
    if (!a.length) throw new Error(`${x} needs a file`);
    opts[x.slice(2)] = a.shift();
  } else if (x.startsWith("--")) throw new Error(`unknown option ${x}`);
  else positional.push(x);
}
const recordPath = opts.record;
const replayPath = opts.replay;
const target = recordPath ? "none" : positional[0];
if (!target) throw new Error("usage: node harness/run.cjs <target> [traces] [seed] | --replay <corpus> | --record <corpus>");
const [countArg = "300", seedArg = "1"] = recordPath ? positional : replayPath ? [] : positional.slice(1);
const [kind, ...rest] = target.split(":");
const targetArg = rest.join(":");
if (!recordPath && !["polyfill", "chromium"].includes(kind)) throw new Error(`unknown target ${target}`);
const polyfill = kind === "polyfill" ? fs.readFileSync(targetArg, "utf8") : "";
const launchOptions =
  kind === "chromium"
    ? { args: ["--enable-blink-features=WebMCP"], ...(targetArg ? { executablePath: targetArg } : {}) }
    : {};
const oraclePath = path.join(root, ".lake", "build", "bin", "oracle");

// --- what is being tested ----------------------------------------------------------------
const git = (dir, ...args) => {
  try {
    return execFileSync("git", ["-C", dir, ...args], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
  } catch {
    return null;
  }
};
// The polyfill's package.json version and its checkout's commit, when it has them.
function polyfillInfo(file) {
  const dir = path.dirname(path.resolve(file));
  let pkg = null;
  for (let d = dir; d !== path.dirname(d) && !pkg; d = path.dirname(d)) {
    const p = path.join(d, "package.json");
    if (fs.existsSync(p)) pkg = JSON.parse(fs.readFileSync(p, "utf8"));
  }
  return { path: shownPath(file), package: pkg?.name ?? null, version: pkg?.version ?? null,
    commit: git(dir, "rev-parse", "HEAD"), remote: git(dir, "remote", "get-url", "origin") };
}
// A local path as results files show it: relative to its git checkout, named after the
// checkout's folder, so the file doesn't carry the machine's own paths.
function shownPath(file) {
  const top = git(path.dirname(path.resolve(file)), "rev-parse", "--show-toplevel");
  return top ? path.join(path.basename(top), path.relative(top, path.resolve(file))) : path.basename(file);
}

// --- expected divergences ------------------------------------------------------------------
// Compare dotted version numbers: "<160" holds for 157.0.8103.78.
function versionMatches(range, version) {
  if (!range) return true;
  const m = /^(<=|>=|<|>|=)?\s*([\d.]+)$/.exec(range);
  if (!m || !version) return false;
  const a = version.split(".").map(Number);
  const b = m[2].split(".").map(Number);
  let c = 0;
  for (let i = 0; i < Math.max(a.length, b.length) && !c; i++) c = Math.sign((a[i] || 0) - (b[i] || 0));
  return { "<": c < 0, "<=": c <= 0, ">": c > 0, ">=": c >= 0, "=": c === 0 }[m[1] || "="];
}
function loadExpectations(version) {
  if (opts.noExpectations) return { file: null, active: [], skipped: [] };
  const file = opts.expectations ?? path.join(root, "expectations", `${kind}.json`);
  if (!fs.existsSync(file)) {
    if (opts.expectations) throw new Error(`no such expectations file ${file}`);
    return { file: null, active: [], skipped: [] };
  }
  const all = JSON.parse(fs.readFileSync(file, "utf8")).expectations;
  for (const e of all) {
    for (const k of ["id", "description", "status", "match"]) {
      if (!e[k]) throw new Error(`${file}: expectation ${e.id ?? "?"} has no ${k}`);
    }
    if (!e.issue && !e.spec) throw new Error(`${file}: ${e.id} has neither an issue nor a spec link`);
    if (e.match.actual) {
      new RegExp(e.match.actual);
      new RegExp(e.match.want ?? "");
    } else {
      if (!Array.isArray(e.match.rewrite) || !e.match.rewrite.length) throw new Error(`${file}: ${e.id} has no rewrites`);
      for (const r of e.match.rewrite) new RegExp(r.from, r.flags ?? "");
    }
  }
  const active = all.filter((e) => versionMatches(e.versions, version));
  return { file: path.relative(root, path.resolve(file)), active, skipped: all.filter((e) => !active.includes(e)) };
}
let expectations = { file: null, active: [], skipped: [] };

// --- trace generator -------------------------------------------------------------------
function rng(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
const pick = (r, xs) => xs[Math.floor(r() * xs.length)];
// Weighted pick: [[weight, value], ...].
const choose = (r, pairs) => {
  let x = r() * pairs.reduce((n, [w]) => n + w, 0);
  for (const [w, v] of pairs) if ((x -= w) < 0) return v;
  return pairs[pairs.length - 1][1];
};

// A few names most of the time, so duplicates and re-registration happen often; edge cases
// for the name rule the rest of the time.
const COMMON_NAMES = ["a", "b", "c"];
const OTHER_NAMES = ["tool.x", "t-1", "B", "_", "123"];
const EDGE_NAMES = ["", "has space", "x".repeat(128), "x".repeat(129), "x".repeat(127) + "!",
  "ünï", "é", "Ａ", "ı", "a/b", "a\tb"];
// Mostly schemas that register; the rest fail Web IDL conversion (absent, nonObject) or
// "serialize a tool schema" (unserializable, toJSONNumber, toJSONNull).
const SCHEMAS = [[5, "object"], [1.5, "viaToJSON"], [0.4, "toJSONArray"], [0.3, "absent"],
  [0.3, "unserializable"], [0.2, "nonObject"], [0.3, "toJSONNumber"], [0.2, "toJSONNull"]];
const BEHAVIORS = ["echo", "echo", "keys", "reject", "throwSync", "returnUndefined", "returnText",
  "returnEmpty", "returnNull", "returnNumber", "returnCyclic", "returnFunction", "unregisterSelf",
  "unregisterSelf", "unregisterSelf", "unregisterSelf"];
// The last one has a hint that is not one of its enumeration's values.
const ANNOTATIONS = [[5, null], [1, {}], [1, { effectHint: "none" }],
  [1, { effectHint: "consequential", audienceHint: "developer" }], [0.5, { outputTrustHint: "untrusted" }],
  [0.3, { effectHint: "readOnly" }]];

function genTool(r) {
  return {
    name: choose(r, [[6, pick(r, COMMON_NAMES)], [2.5, pick(r, OTHER_NAMES)], [1.5, pick(r, EDGE_NAMES)]]),
    title: choose(r, [[5, null], [2, "T"], [1, ""], [1, "Tïtle"]]),
    description: choose(r, [[16, "d"], [1, ""], [0.5, null], [1, "Does a thing."]]),
    inputSchema: choose(r, SCHEMAS),
    outputSchema: choose(r, SCHEMAS),
    annotations: choose(r, ANNOTATIONS),
    behavior: pick(r, BEHAVIORS),
  };
}

// The frame tree the harness serves, in tree order; it must match `harnessDocs` in
// WebMCP/Model.lean. `allow` is whether the <iframe> delegates "tool-composition". Origins 0-2 are
// served locally (ORIGINS below); origin 3 has no document.
const DOCS = [
  { origin: 0, parent: null, allow: false },
  { origin: 0, parent: 0, allow: false },
  { origin: 2, parent: 1, allow: true },
  { origin: 1, parent: 0, allow: true },
  { origin: 1, parent: 0, allow: false },
];
// Signals belong to the document that uses them: signal n lives in document n/3.
const SIGNALS_PER_DOC = 3;
const sameOrigin = (d) => DOCS.flatMap((x, i) => (x.origin === DOCS[d].origin ? [i] : []));
// In a multi-document trace, most operations still run in the top-level document.
const genDoc = (r) => choose(r, [[10, 0], [3, 1], [2, 2], [3, 3], [1, 4]]);
const genOrigins = (r, multi) => {
  if (r() < (multi ? 0.6 : 0.9)) return [];
  const n = 1 + Math.floor(r() * 2);
  return Array.from({ length: n }, () => choose(r, [[3, `origin:${Math.floor(r() * 4)}`],
    [1, `path:${Math.floor(r() * 3)}`], [0.3, "invalid"], [0.3, "insecure"], [0.2, "star"]]));
};
// registerTool()'s options: exposedToOrigins, and now and then composedUnderAncestorOrigins.
const genExposure = (r, multi) => {
  const exposure = { exposedToOrigins: genOrigins(r, multi) };
  if (r() < 0.15) {
    exposure.composedUnderAncestorOrigins = choose(r, [[3, ["star"]], [2, [`origin:${Math.floor(r() * 4)}`]],
      [1, ["star", "origin:0"]], [1, ["insecure"]], [1, []]]);
  }
  return exposure;
};
// The window a ToolSource is made for: mostly the document's own or another of the frame tree, and
// now and then (DOCS.length) one whose browsing context was discarded.
const genTarget = (r, multi, doc) =>
  multi ? choose(r, [[5, doc], [5, Math.floor(r() * DOCS.length)], [0.5, DOCS.length]])
    : r() < 0.95 ? 0 : DOCS.length;

function genTrace(r) {
  const ops = [];
  const len = 3 + Math.floor(r() * 12);
  // Half the traces stay in the top-level document, so single-document behaviour stays as well
  // covered as before frames were modelled; the other half spread over the frame tree.
  const multi = r() < 0.5;
  // One trace in ten opens with the makings of a race: a tool whose callback aborts its own
  // registration signal, called in the same script as a registration with that signal. The task
  // that resolves the registration and the callback may run in either order.
  if (r() < 0.1) {
    const plain = { title: null, description: "d", inputSchema: "object", outputSchema: "object", annotations: null };
    const [first, second] = r() < 0.5 ? ["a", "b"] : ["b", "c"];
    ops.push({ op: "register", name: first, ...plain, behavior: "unregisterSelf", signal: 0, exposedToOrigins: [], doc: 0 },
      { op: "toolSource", target: 0, fromOrigins: [], signal: null, doc: 0 },
      { op: "concurrent", actions: [
        { act: "execute", pending: true, input: "obj:1", rc: 0, ri: 0, signal: "none" },
        { act: "register", name: second, ...plain, behavior: pick(r, BEHAVIORS), signal: null, exposedToOrigins: [], aim: 0 },
      ], doc: 0 });
  }
  for (let i = 0; i < len; i++) {
    const k = r();
    const doc = multi ? genDoc(r) : 0;
    const signal = () => SIGNALS_PER_DOC * doc + Math.floor(r() * SIGNALS_PER_DOC);
    const input = () => {
      const n = Math.floor(r() * 10);
      return choose(r, [[7, `obj:${n}`], [0.8, "omitted"], [0.4, "undefined"], [0.8, `fn:${n}`],
        [0.6, "toJSONArray"], [0.5, "toJSONNumber"], [0.4, "toJSONNull"], [0.4, "null"],
        [0.5, "cyclic"]]);
    };
    if (k < 0.3) {
      ops.push({ op: "register", ...genTool(r), signal: r() < 0.5 ? signal() : null,
        ...genExposure(r, multi), doc });
    } else if (k < 0.33) {
      ops.push({ op: "registerAbortSync", ...genTool(r), signal: signal(), ...genExposure(r, multi), doc });
    } else if (k < 0.4) {
      ops.push({ op: "abort", signal: signal() });
    } else if (k < 0.54) {
      ops.push({ op: "toolSource", target: genTarget(r, multi, doc), fromOrigins: genOrigins(r, multi),
        signal: r() < 0.15 ? signal() : null, doc });
    } else if (k < 0.6) {
      ops.push({ op: "readTools", pending: true, rs: r() });
    } else if (k < 0.88 || i < 3) {
      ops.push({ op: "execute", pending: true, input: input(), rc: r(), ri: r(), rd: r() });
    } else {
      // Calls started from one script and awaited together.
      const actions = [];
      const n = 2 + Math.floor(r() * 3);
      for (let j = 0; j < n; j++) {
        const a = r();
        if (a < 0.25) {
          actions.push({ act: "register", ...genTool(r), signal: r() < 0.6 ? signal() : null,
            ...genExposure(r, multi), aim: r() });
        } else if (a < 0.4) {
          actions.push({ act: "abort", signal: signal(), aim: r() });
        } else if (a < 0.55) {
          actions.push({ act: "toolSource", target: genTarget(r, multi, doc),
            fromOrigins: genOrigins(r, multi), signal: r() < 0.15 ? signal() : null });
        } else if (a < 0.9 || j === 0) {
          actions.push({ act: "execute", pending: true, input: input(), rc: r(), ri: r(),
            signal: choose(r, [[5, "none"], [3, "live"], [1, "aborted"]]) });
        } else {
          actions.push({ act: "cancel", target: Math.floor(r() * j) });
        }
      }
      ops.push({ op: "concurrent", actions, doc });
    }
  }
  return ops;
}

// waitForToolsUntil() calls, sprinkled into a trace from their own random stream.
const READINESS_ARGS = [[3, "fulfilled"], [3, "rejected"], [2, "pending"], [1, "value"], [1, "missing"]];
function withWaits(ops, r) {
  if (r() < 0.5) return ops;
  const out = [...ops];
  const n = 1 + Math.floor(r() * 2);
  for (let i = 0; i < n; i++) {
    const at = Math.floor(r() * (out.length + 1));
    const doc = choose(r, [[4, 0], [1, 1], [1, 2], [1, 3], [1, 4]]);
    out.splice(at, 0, { op: "waitForToolsUntil", arg: choose(r, READINESS_ARGS), doc });
  }
  return out;
}

// Some tools are registered without naturalLanguageProperties (`nlp: false`), decided from
// another random stream of their own, so the rest of each trace stays as it was. Such a tool has
// none of the members that go inside naturalLanguageProperties.
const NLP_MEMBERS = ["title", "description", "inputSchema", "outputSchema", "annotations"];
function withShapes(ops, r) {
  const shape = (t) => {
    if (r() >= 0.2) return t;
    const bare = { ...t, nlp: false };
    for (const k of NLP_MEMBERS) delete bare[k];
    return bare;
  };
  return ops.map((op) => {
    if (op.op === "register" || op.op === "registerAbortSync") return shape(op);
    if (op.op !== "concurrent") return op;
    return { ...op, actions: op.actions.map((a) => (a.act === "register" ? shape(a) : a)) };
  });
}

// Execute ops need a Tool that some earlier read of a ToolSource returned, and readTools ops a
// ToolSource whose constructor didn't throw. The oracle's answers to the earlier operations say
// which exist, so each such op is resolved against the trace so far.
const parseTools = (o, holder) => {
  if (!o || !o.startsWith("tools:") || o === "tools:") return [];
  return o.slice(6).split(";").map((e) => {
    const at = /@(\d+)$/.exec(e);
    return { name: e.split("|")[0], src: at ? Number(at[1]) : holder };
  });
};
// The outcome of each action of a `concurrent` op, or null where the allowed branches differ.
function actionOutcomes(o) {
  const lists = (o.startsWith("any:") ? JSON.parse(o.slice(4)) : [o]).map((a) => JSON.parse(a.slice(4)));
  return lists[0].map((x, j) => (lists.every((l) => l[j] === x) ? x : null));
}
// The reads of `ops`, in order (the document that holds the Tools, and the Tools every allowed
// branch returned), and the ToolSources (whether one was made, and in which document).
function bookkeeping(ops, outcomes) {
  const reads = [];
  const sources = [];
  ops.forEach((op, i) => {
    const doc = op.doc ?? 0;
    if (op.op === "toolSource") {
      sources.push({ ok: !outcomes[i].startsWith("threw:"), doc });
      reads.push({ holder: doc, tools: parseTools(outcomes[i], doc) });
    } else if (op.op === "readTools") {
      reads.push({ holder: doc, tools: parseTools(outcomes[i], doc) });
    } else if (op.op === "concurrent") {
      const outs = actionOutcomes(outcomes[i]);
      op.actions.forEach((a, j) => {
        if (a.act !== "toolSource") return;
        sources.push({ ok: !outs[j]?.startsWith("threw:"), doc });
        reads.push({ holder: doc, tools: parseTools(outs[j], doc) });
      });
    }
  });
  return { reads, sources };
}
// Pick a Tool for a pending execute. The document whose script calls its execute() is the one
// that made the ToolSource or one same-origin with it, which can reach the Tool through the
// other document's window; in a `concurrent` operation it is that operation's document. The
// spec's caller document is the one that made the ToolSource either way.
// Reads may hold nulls for Tools not to pick.
function pickTool(p, reads, doc) {
  const avail = reads.map((c, i) => [c, i]).filter(([c]) => c.tools.some((t) => t) &&
    (doc === undefined || DOCS[c.holder].origin === DOCS[doc].origin));
  if (!avail.length) return null;
  const [c, call] = avail[Math.floor(p.rc * avail.length)];
  const kept = c.tools.map((t, i) => i).filter((i) => c.tools[i]);
  const index = kept[Math.floor(p.ri * kept.length)];
  return { call, index, holder: c.holder, tool: c.tools[index] };
}
function resolveOne(op, ops, outcomes) {
  const { reads, sources } = bookkeeping(ops, outcomes);
  if (op.op === "readTools") {
    const made = sources.map((x, i) => [x, i]).filter(([x]) => x.ok);
    if (!made.length) return null;
    const [x, source] = made[Math.floor(op.rs * made.length)];
    return { op: "readTools", source, doc: x.doc };
  }
  if (op.op === "execute") {
    const t = pickTool(op, reads);
    if (!t) return null;
    const callers = sameOrigin(t.holder);
    const doc = op.rd < 0.7 ? t.holder : callers[Math.floor(((op.rd - 0.7) / 0.3) * callers.length)];
    return { op: "execute", call: t.call, index: t.index, input: op.input, doc };
  }
  // An execute with no Tool to use becomes an abort, so later actions keep their positions. Most
  // aborts after an execute aim at the signal its tool was registered with, and so do some
  // registrations, which a callback that aborts that signal can then race, so the races the
  // spec's notes discuss come up often.
  let aimed = null;
  const actions = op.actions.map((a) => {
    if (a.act === "abort") {
      const { aim, ...rest } = a;
      return aim < 0.6 && aimed != null ? { ...rest, signal: aimed } : rest;
    }
    if (a.act === "register") {
      const { aim, ...rest } = a;
      return aim < 0.6 && aimed != null ? { ...rest, signal: aimed } : rest;
    }
    if (a.act !== "execute") return a;
    // Half the time, a tool whose callback unregisters it, when there is one: the races need one.
    const selfish = reads.map((c) => ({ ...c, tools: c.tools.map((tool) =>
      (registration(ops, outcomes, tool)?.behavior === "unregisterSelf" ? tool : null)) }));
    const t = (a.rc < 0.5 && pickTool({ rc: a.rc * 2, ri: a.ri }, selfish, op.doc)) || pickTool(a, reads, op.doc);
    if (!t) return { act: "abort", signal: SIGNALS_PER_DOC * op.doc };
    const sig = registration(ops, outcomes, t.tool)?.signal;
    if (sig != null && Math.floor(sig / SIGNALS_PER_DOC) === op.doc) aimed = sig;
    return { act: "execute", call: t.call, index: t.index, input: a.input, signal: a.signal };
  });
  return { ...op, actions };
}
// The registration of the tool a picked Tool most likely names: the last successful one of that
// name in its source document.
function registration(ops, outcomes, tool) {
  for (let j = ops.length - 1; j >= 0; j--) {
    const o = ops[j];
    if (o.op === "register" && o.name === tool.name && (o.doc ?? 0) === tool.src && outcomes[j] === "ok") return o;
  }
  return null;
}
const needsTool = (op) => op.op === "execute" || op.op === "concurrent" || op.op === "readTools";

// --- oracle ----------------------------------------------------------------------------
// Not started when replaying, so a recorded corpus runs without a Lean toolchain.
const oracle = replayPath ? null : spawn(oraclePath, [], { stdio: ["pipe", "pipe", "inherit"] });
const waiting = [];
if (oracle) {
  readline.createInterface({ input: oracle.stdout }).on("line", (l) => waiting.shift()(JSON.parse(l)));
  oracle.on("exit", (code) => {
    if (waiting.length) throw new Error(`oracle exited with ${code}`);
  });
}
const ask = async (ops) => {
  const want = await new Promise((res) => {
    waiting.push(res);
    oracle.stdin.write(JSON.stringify(ops) + "\n");
  });
  if (want.includes("invalid-request")) throw new Error(`harness bug: ${JSON.stringify(ops)}`);
  return want;
};

// Random traces with their execute and readTools ops resolved against the oracle's answers.
async function generate(count, seed) {
  const r = rng(seed);
  const waits = rng(seed ^ 0x2f6b9a1d);
  const shapes = rng(seed ^ 0x51c3e8b7);
  const traces = [];
  for (let t = 0; t < count; t++) {
    const ops = [];
    let known = [];
    for (const op of withShapes(withWaits(genTrace(r), waits), shapes)) {
      if (!needsTool(op)) { ops.push(op); continue; }
      if (known.length !== ops.length) known = await ask(ops);
      const resolved = resolveOne(op, ops, known);
      if (resolved) ops.push(resolved);
    }
    traces.push({ ops, want: await ask(ops) });
  }
  return traces;
}

// --- the implementation, in the page ---------------------------------------------------
// Each document of the frame tree is served on its origin with `pageRunner` installed, and each
// operation runs in the document it names. Origin URLs are filled in by `serveFrames()`.
const ORIGINS = [];
let topUrl = null;

// Installed in every document as `window.__webmcpRun(op)`, which runs one operation there and
// returns its outcome string. State (signals, ToolSources, Tool objects) lives on the document's
// window.
function pageRunner(origins, docOrigins) {
  const tm = window.toolManager;
  const controllers = new Map();
  const controller = (n) => {
    if (!controllers.has(n)) controllers.set(n, new AbortController());
    return controllers.get(n);
  };
  // The Tools each read of a ToolSource returned, by the index of the read in the trace, and the
  // ToolSources this document made, by their index in the trace.
  const handles = (window.__webmcpHandles = new Map());
  const sources = new Map();
  const cyclic = () => { const o = {}; o.self = o; return o; };
  const schemas = {
    object: () => ({ type: "object" }),
    viaToJSON: () => ({ toJSON() { return { type: "object", via: "toJSON" }; } }),
    toJSONArray: () => ({ toJSON() { return []; } }),
    unserializable: cyclic,
    nonObject: () => "x",
    toJSONNumber: () => ({ toJSON() { return 5; } }),
    toJSONNull: () => ({ toJSON() { return null; } }),
  };
  const behaviors = {
    echo: async (input) => input,
    keys: async (input) => Object.keys(input),
    reject: async () => { throw new Error("no"); },
    throwSync: () => { throw new Error("no"); },
    returnUndefined: async () => undefined,
    returnText: async () => "hi",
    returnEmpty: async () => "",
    returnNull: async () => null,
    returnNumber: async () => 5,
    returnCyclic: async () => cyclic(),
    returnFunction: async () => () => {},
  };
  const inputs = (s) => {
    const [k, n] = s.split(":");
    if (k === "obj") return [{ n: Number(n) }];
    if (k === "fn") return [{ n: Number(n), f() {} }];
    if (k === "omitted") return [];
    if (k === "undefined") return [undefined];
    if (k === "null") return [null];
    if (k === "toJSONNumber") return [{ toJSON() { return 5; } }];
    if (k === "toJSONNull") return [{ toJSON() { return null; } }];
    if (k === "toJSONArray") return [{ toJSON() { return [7]; } }];
    return [cyclic()];
  };
  const originArg = (a) => {
    const [k, n] = a.split(":");
    if (k === "origin") return origins[Number(n)];
    if (k === "path") return `${origins[Number(n)]}/some/path?q=1`;
    if (k === "invalid") return "not a url";
    if (k === "star") return "*";
    return "http://example.com";
  };
  const tool = (op) => {
    const t = { name: op.name, execute: behaviors[op.behavior] };
    // Aborts the tool's own registration signal while it runs, then resolves with its input.
    if (op.behavior === "unregisterSelf") {
      t.execute = async (input) => {
        if (op.signal != null) controller(op.signal).abort();
        return input;
      };
    }
    // `nlp: false` registers the tool without naturalLanguageProperties.
    if (op.nlp === false) return t;
    const p = (t.naturalLanguageProperties = {});
    if (op.title !== null) p.title = op.title;
    if (op.description !== null) p.description = op.description;
    if (op.inputSchema !== "absent") p.inputSchema = schemas[op.inputSchema]();
    if (op.outputSchema !== "absent") p.outputSchema = schemas[op.outputSchema]();
    if (op.annotations !== null) p.annotations = { ...op.annotations };
    return t;
  };
  // registerTool()'s arguments. The draft's text takes the signal and the origins in a second
  // argument; Chromium and WPT take them as members of the tool (webmcp#441). They are passed both
  // ways, so an implementation of either shape gets them: Web IDL ignores the members and the
  // argument it doesn't know.
  const registerArgs = (op, signal) => {
    const options = signal == null ? {} : { signal };
    for (const k of ["exposedToOrigins", "composedUnderAncestorOrigins"]) {
      if (op[k] !== undefined) options[k] = op[k].map(originArg);
    }
    return [{ ...tool(op), ...options }, options];
  };
  // Every window of the frame tree, in tree order, so a Tool's `source` can be named by index.
  const windows = () => {
    const out = [];
    const walk = (w) => { out.push(w); for (let i = 0; i < w.length; i++) walk(w.frames[i]); };
    walk(window.top);
    return out;
  };
  // The windows this document can script: its own and the same-origin ones. A Tool belongs to
  // the realm whose ToolSource listed it, and so do the promise its execute() returns and the
  // exception that rejects it, whichever document's script makes the call.
  const realms = () => windows().filter((w) => { try { return !!w.document; } catch { return false; } });
  const isA = (v, type) => realms().some((w) => typeof w[type] === "function" && v instanceof w[type]);
  // Only real TypeErrors and DOMExceptions count; anything else is reported as such. A
  // ToolExecutionError must carry what the callbacks here reject with, `new Error("no")`: its
  // message, and a clone of it as `cause`.
  const errName = (e) => {
    if (!isA(e, "DOMException") && !isA(e, "TypeError")) return `err:non-standard:${e?.name}`;
    if (e.name !== "ToolExecutionError") return `err:${e.name}`;
    const ok = e.message === "no" && isA(e.cause, "Error") && e.cause.message === "no";
    return ok ? "err:ToolExecutionError" : `err:ToolExecutionError!message=${e.message},cause=${String(e.cause)}`;
  };
  // A value as outcomes print it: its JSON, or what JSON can't say.
  const show = (v) => {
    if (v === undefined) return "undefined";
    if (typeof v === "function") return "function";
    try { return JSON.stringify(v); } catch { return v.self === v ? "cyclic" : "unprintable"; }
  };
  const annotations = (a) =>
    a == null ? String(a) : JSON.stringify({ effectHint: a.effectHint,
      outputTrustHint: a.outputTrustHint, audienceHint: a.audienceHint });
  // `@<document>` when the Tool's source is another window, and a note when its `origin` is not
  // that document's.
  const view = (t) => {
    const all = windows();
    const src = all.indexOf(t.source);
    let suffix = t.source === window ? "" : `@${src < 0 ? String(t.source) : src}`;
    if (src >= 0 && t.origin !== origins[docOrigins[src]]) suffix += `!origin=${String(t.origin)}`;
    return [t.name, String(t.title), t.description, show(t.inputSchema), show(t.outputSchema),
      annotations(t.annotations)].join("|") + suffix;
  };
  // A promise-returning method must return a promise, never throw; settle it with a timeout.
  const settle = async (call, onValue) => {
    let p;
    try { p = call(); } catch (e) { return `threw:${errName(e)}`; }
    if (!isA(p, "Promise")) return "not-a-promise";
    let timer;
    const timeout = new Promise((_, rej) => { timer = setTimeout(() => rej("timeout"), 5000); });
    try {
      return onValue(await Promise.race([p, timeout]));
    } catch (e) {
      return e === "timeout" ? "timeout" : errName(e);
    } finally {
      clearTimeout(timer);
    }
  };
  const done = (v) => (v === undefined ? "ok" : `fulfilled:${String(v)}`);
  const result = (r) => `result:${show(r)}`;
  // The Tool, from whichever same-origin document's ToolSource listed it. (If the implementation
  // listed fewer tools than the spec does, this is undefined and calling its execute() throws a
  // TypeError.)
  const handle = (op) => (windows()[op.holder].__webmcpHandles.get(op.call) || [])[op.index];
  // A window whose browsing context was discarded: an <iframe>'s, once the <iframe> is removed.
  const discarded = () => {
    const frame = document.createElement("iframe");
    document.body.append(frame);
    const w = frame.contentWindow;
    frame.remove();
    return w;
  };
  // new ToolSource() for the window of the document the action names. It notes when the
  // ToolSource last changed, so a read can wait for it to catch up.
  const newSource = (a) => {
    const target = a.target >= docOrigins.length ? discarded() : windows()[a.target];
    const options = {};
    if (a.fromOrigins !== undefined) options.fromOrigins = a.fromOrigins.map(originArg);
    if (a.signal != null) options.signal = controller(a.signal).signal;
    const entry = { source: new ToolSource(target, options), changed: performance.now() };
    entry.source.addEventListener("change", () => { entry.changed = performance.now(); });
    sources.set(a.sourceSlot, entry);
  };
  // Read a ToolSource's tools once the page has settled: the ToolSource gets them from tasks, so
  // wait until it has not changed for a while.
  const QUIET = 40;
  const read = async (slot, sourceSlot) => {
    const entry = sources.get(sourceSlot);
    if (!entry) return "no-tool-source";
    const start = performance.now();
    for (;;) {
      const now = performance.now();
      const since = now - Math.max(start, entry.changed);
      if (since >= QUIET || now - start > 2000) break;
      await new Promise((res) => setTimeout(res, QUIET - since));
    }
    const tools = [...entry.source.tools];
    handles.set(slot, tools);
    return "tools:" + tools.map(view).join(";");
  };
  // Start every action of a `concurrent` operation from this one script, then await them all.
  // `settle` makes each call before its first await, so all calls start before any settles. The
  // ToolSources made here are read last, once every call has settled.
  const concurrent = async (op) => {
    const execSignals = new Map();
    const made = [];
    const started = op.actions.map((a, i) => {
      if (a.act === "register") {
        const signal = a.signal == null ? null : controller(a.signal).signal;
        return settle(() => tm.registerTool(...registerArgs(a, signal)), done);
      } else if (a.act === "abort") {
        controller(a.signal).abort();
        return "ok";
      } else if (a.act === "toolSource") {
        try { newSource(a); } catch (e) { return `threw:${errName(e)}`; }
        made.push(i);
        return null;
      } else if (a.act === "execute") {
        const options = {};
        if (a.signal !== "none") {
          const ac = new AbortController();
          if (a.signal === "aborted") ac.abort();
          execSignals.set(i, ac);
          options.signal = ac.signal;
        }
        const [input] = inputs(a.input);
        return settle(() => handle(a).execute(input, options), result);
      }
      execSignals.get(a.target)?.abort();
      return "ok";
    });
    const out = await Promise.all(started);
    for (const i of made) out[i] = await read(op.actions[i].slot, op.actions[i].sourceSlot);
    return "all:" + JSON.stringify(out);
  };
  // waitForToolsUntil() returns or throws synchronously. A rejected promise passed to it must be
  // marked as handled by the method's reaction; if it isn't, an unhandledrejection event reports
  // it. Waiting a little lets that event fire.
  const waitForToolsUntil = async (op) => {
    const reason = new Error("not ready");
    let unhandled = false;
    const onUnhandled = (e) => {
      if (e.reason === reason) { unhandled = true; e.preventDefault(); }
    };
    window.addEventListener("unhandledrejection", onUnhandled);
    let out;
    try {
      const args = {
        missing: () => [],
        fulfilled: () => [Promise.resolve()],
        rejected: () => [Promise.reject(reason)],
        pending: () => [new Promise(() => {})],
        value: () => [5],
      }[op.arg]();
      const v = tm.waitForToolsUntil(...args);
      out = v === undefined ? "returned" : `returned-value:${String(v)}`;
    } catch (e) {
      out = `threw:${errName(e)}`;
    }
    await new Promise((res) => setTimeout(res, 30));
    window.removeEventListener("unhandledrejection", onUnhandled);
    return unhandled ? `${out}+unhandledrejection` : out;
  };
  window.__webmcpRun = async (op) => {
    if (op.op === "concurrent") return concurrent(op);
    if (op.op === "waitForToolsUntil") return waitForToolsUntil(op);
    if (op.op === "register") {
      const signal = op.signal == null ? null : controller(op.signal).signal;
      return settle(() => tm.registerTool(...registerArgs(op, signal)), done);
    } else if (op.op === "registerAbortSync") {
      const ac = controller(op.signal);
      // Abort right after the call returns, before anything awaits its promise.
      const call = () => {
        try {
          return tm.registerTool(...registerArgs(op, ac.signal));
        } finally {
          ac.abort();
        }
      };
      return settle(call, done);
    } else if (op.op === "abort") {
      controller(op.signal).abort();
      return "ok";
    } else if (op.op === "toolSource") {
      try { newSource(op); } catch (e) { return `threw:${errName(e)}`; }
      return read(op.slot, op.sourceSlot);
    } else if (op.op === "readTools") {
      return read(op.slot, op.source);
    } else {
      return settle(() => handle(op).execute(...inputs(op.input)), result);
    }
  };
}

// Serve every document of the frame tree, each on its own origin, with the polyfill (if any)
// and `pageRunner`. Origins 0 and 1 share a port and differ by host; origin 2 has another port.
async function serveFrames() {
  const page = (doc) => {
    const frames = DOCS.flatMap((d, i) => (d.parent === doc ? [i] : []))
      .map((i) => `<iframe src="${ORIGINS[DOCS[i].origin]}/doc/${i}"${DOCS[i].allow ? ' allow="tool-composition"' : ""}></iframe>`);
    return `<!doctype html>${polyfill ? `<script>${polyfill}</script>` : ""}` +
      `<script>(${pageRunner})(${JSON.stringify([...ORIGINS, "https://other.example"])}, ` +
      `${JSON.stringify(DOCS.map((d) => d.origin))})</script>${frames.join("")}`;
  };
  const server = () => new Promise((res) => {
    const s = http.createServer((req, rsp) => {
      const m = /^\/doc\/(\d+)$/.exec(req.url);
      rsp.writeHead(m ? 200 : 404, { "content-type": "text/html" });
      rsp.end(m ? page(Number(m[1])) : "");
    });
    s.listen(0, "127.0.0.1", () => res(s));
  });
  const [a, b] = [await server(), await server()];
  ORIGINS.push(`http://127.0.0.1:${a.address().port}`, `http://localhost:${a.address().port}`,
    `http://127.0.0.1:${b.address().port}`);
  topUrl = `${ORIGINS[0]}/doc/0`;
  return [a, b];
}

// The Playwright frame of each document, by its URL.
function docFrames(page) {
  const byUrl = new Map(page.frames().map((f) => [f.url(), f]));
  return DOCS.map((d, i) => byUrl.get(`${ORIGINS[d.origin]}/doc/${i}`));
}

async function runInPage(page, ops) {
  await page.goto(topUrl);
  const frames = docFrames(page);
  // The document that holds each read's Tools, and the one that made each ToolSource.
  const holders = [];
  const makers = [];
  const out = [];
  for (const op of ops) {
    const doc = op.op === "abort" ? Math.floor(op.signal / SIGNALS_PER_DOC) : (op.doc ?? 0);
    let arg = op;
    if (op.op === "toolSource") {
      arg = { ...op, slot: holders.length, sourceSlot: makers.length };
      holders.push(doc);
      makers.push(doc);
    } else if (op.op === "readTools") {
      if (makers[op.source] !== doc) throw new Error("bad trace");
      arg = { ...op, slot: holders.length };
      holders.push(doc);
    } else if (op.op === "execute") {
      arg = { ...op, holder: holders[op.call] };
    } else if (op.op === "concurrent") {
      // Each ToolSource action takes the next read and source index; executes refer to earlier
      // reads only.
      const before = holders.length;
      arg = { ...op, actions: op.actions.map((a) => {
        if (a.act === "execute") return { ...a, holder: holders[a.call] };
        if (a.act !== "toolSource") return a;
        holders.push(doc);
        makers.push(doc);
        return { ...a, slot: holders.length - 1, sourceSlot: makers.length - 1 };
      }) };
      if (arg.actions.some((a) => a.act === "execute" && a.call >= before)) throw new Error("bad trace");
    }
    out.push(await frames[doc].evaluate((a) => window.__webmcpRun(a), arg));
  }
  return out;
}

// --- comparison ------------------------------------------------------------------------
// Whether expectation e's conditions on the operation and the trace so far hold: every field in
// `where` equals the op's, and each `after` entry equals the fields of some earlier op, or of an
// action of an earlier `concurrent` op.
function conditionsHold(e, op, before) {
  const has = (o, fields) => Object.entries(fields).every(([k, v]) => o[k] === v);
  const m = e.match;
  if (m.where && !has(op, m.where)) return false;
  const seen = before.flatMap((o) => [o, ...(o.actions ?? [])]);
  return (m.after ?? []).every((c) => seen.some((o) => has(o, c)));
}
// The expectation that explains getting `got` where the model says `want`: its op matches, its
// conditions hold, and either applying its rewrites to want, in order, as
// String.prototype.replace(new RegExp(from, flags), to), gives exactly got, or (with `actual`)
// want matches the regex `want` and got the regex `actual`.
function expectedBy(op, want, got, before) {
  for (const e of expectations.active) {
    const m = e.match;
    if (![].concat(m.op).includes(op.op) || !conditionsHold(e, op, before)) continue;
    const rewrite = (w) => m.rewrite.reduce((x, r) => x.replace(new RegExp(r.from, r.flags ?? ""), r.to), w);
    if (m.actual ? new RegExp(m.want ?? "").test(want) && new RegExp(m.actual).test(got) : rewrite(want) === got) return e;
  }
  return null;
}
// Judge one outcome: null if `got` isn't allowed, else the expectations it took (none when it
// agrees). `any:[...]` allows any of the outcomes listed (taking the one needing the fewest
// expectations), and `all:[...]` judges a `concurrent` op's actions one by one, each as an op
// of its own kind in the concurrent op's document, marked `concurrent: true`.
function judge(op, want, got, before) {
  if (want === got) return [];
  if (want.startsWith("any:")) {
    let best = null;
    for (const w of JSON.parse(want.slice(4))) {
      const r = judge(op, w, got, before);
      if (r && (!best || r.length < best.length)) best = r;
    }
    return best;
  }
  if (want.startsWith("all:") && got.startsWith("all:")) {
    const [w, g] = [want, got].map((o) => JSON.parse(o.slice(4)));
    if (w.length !== g.length || w.length !== op.actions.length) return null;
    const { actions, ...rest } = op;
    const ids = [];
    let unexplained = false;
    for (let i = 0; i < w.length; i++) {
      const r = judge({ ...rest, ...actions[i], op: actions[i].act, concurrent: true }, w[i], g[i], before);
      if (r) ids.push(...r);
      else unexplained = true;
    }
    // An action that a `stop` expectation explains leaves the states apart, so the other actions
    // of the operation may differ too.
    return unexplained && !ids.some((e) => e.stop) ? null : ids;
  }
  const e = expectedBy(op, want, got, before);
  return e ? [e] : null;
}
// Compare one trace call by call. Expected divergences are tallied and the trace goes on, or, for
// an expectation with `stop` (one that leaves the states apart), ends without failing. The first
// unexpected one ends the comparison (bad is its index), since the model's state and the
// implementation's may differ from there on.
function compare(ops, want, got) {
  const r = { agree: 0, expected: {}, bad: -1, stopped: -1 };
  for (let i = 0; i < ops.length; i++) {
    const es = judge(ops[i], want[i], got[i], ops.slice(0, i));
    if (!es) {
      r.bad = i;
      break;
    }
    if (!es.length) {
      r.agree++;
      continue;
    }
    for (const e of es) r.expected[e.id] = (r.expected[e.id] || 0) + 1;
    if (es.some((e) => e.stop)) {
      r.stopped = i;
      break;
    }
  }
  return r;
}
const kindOf = (o) => (/^(tools|result|any|all):/.test(o) ? o.split(":")[0] : o);
// The first unexpected disagreement in a run, as a category such as "execute: spec err:X / impl result".
function mismatchKey(ops, want, got) {
  const { bad } = compare(ops, want, got);
  return bad < 0 ? null : `${ops[bad].op}: spec ${kindOf(want[bad])} / impl ${kindOf(got[bad])}`;
}

// Remove op i. Removing an op that reads a ToolSource also removes the executes that use its
// Tools, removing one that makes a ToolSource also removes the readTools of it, and later ops are
// renumbered. A concurrent op that loses an execute goes as a whole, since its cancels refer to
// actions by position.
function removeAt(ops, i) {
  const made = (o) => (o.op === "toolSource" ? 1 : o.op === "concurrent" ? o.actions.filter((a) => a.act === "toolSource").length : 0);
  const reads = (o) => (o.op === "readTools" ? 1 : made(o));
  const count = (f) => ops.slice(0, i).reduce((n, o) => n + f(o), 0);
  const [r0, rk, s0, sk] = [count(reads), reads(ops[i]), count(made), made(ops[i])];
  const gone = (e) => e.call >= r0 && e.call < r0 + rk;
  const fix = (e) => (e.call >= r0 + rk ? { ...e, call: e.call - rk } : e);
  let out = ops.flatMap((o, j) => {
    if (j === i) return [];
    let n = o;
    let dead = false;
    if (o.op === "execute") [dead, n] = [gone(o), fix(o)];
    else if (o.op === "readTools") {
      dead = o.source >= s0 && o.source < s0 + sk;
      if (o.source >= s0 + sk) n = { ...o, source: o.source - sk };
    } else if (o.op === "concurrent") {
      dead = o.actions.some((a) => a.act === "execute" && gone(a));
      n = { ...o, actions: o.actions.map((a) => (a.act === "execute" ? fix(a) : a)) };
    }
    return [dead ? { ...n, dead: true } : n];
  });
  // Ops that lost what they refer to go too, one at a time, since each may renumber the rest.
  for (let d; (d = out.findIndex((o) => o.dead)) >= 0; ) out = removeAt(out, d);
  return out;
}

// Shrink a failing trace by removing ops while it still fails the same way. A removal that
// leaves an execute pointing past the tools its read now returns is skipped.
async function shrink(page, ops, key) {
  let cur = ops;
  for (let changed = true; changed; ) {
    changed = false;
    for (let i = 0; i < cur.length; i++) {
      const cand = removeAt(cur, i);
      let want;
      try { want = await ask(cand); } catch { continue; }
      const got = await runInPage(page, cand);
      if (mismatchKey(cand, want, got) === key) { cur = cand; changed = true; break; }
    }
  }
  return cur;
}

function printMismatch(key, f, label) {
  console.log(`\nMISMATCH ${key} (first unexpected divergence in ${f.traces} traces)\n  ${label}:`);
  f.ops.forEach((o, i) => console.log(`   ${JSON.stringify(o)}\n      spec: ${f.want[i]}\n      impl: ${f.got[i]}`));
}

// How often each kind of outcome occurs per op, so gaps in what the corpus exercises show.
function coverage(traces) {
  const counts = new Map();
  for (const { ops, want } of traces) {
    ops.forEach((o, i) => {
      const k = `${o.op.padEnd(18)} ${want[i] === "tools:" ? "tools (empty)" : kindOf(want[i])}`;
      counts.set(k, (counts.get(k) || 0) + 1);
    });
  }
  return [...counts].sort().map(([k, n]) => `  ${k.padEnd(48)} ${n}`).join("\n");
}

(async () => {
  if (recordPath) {
    const traces = await generate(Number(countArg), Number(seedArg));
    fs.writeFileSync(recordPath, JSON.stringify({ spec: specSha, seed: Number(seedArg), traces }) + "\n");
    console.log(`recorded ${traces.length} traces to ${recordPath}\n\noutcomes per op:\n${coverage(traces)}`);
    oracle.stdin.end();
    return;
  }
  const browser = await chromium.launch(launchOptions);
  const browserVersion = browser.version();
  const implementation =
    kind === "polyfill"
      ? { kind, ...polyfillInfo(targetArg) }
      : { kind, executable: targetArg || "playwright-bundled", version: browserVersion };
  expectations = loadExpectations(implementation.version);
  console.log(`target ${target}, browser ${browserVersion}` +
    (kind === "polyfill" ? `, polyfill ${implementation.version ?? "?"} at ${implementation.commit?.slice(0, 7) ?? "?"}` : ""));
  console.log(expectations.file
    ? `expectations ${expectations.file}: ${expectations.active.length} apply` +
      (expectations.skipped.length ? `, ${expectations.skipped.length} not for this version` : "")
    : "no expectations: every divergence counts as unexpected");
  const servers = await serveFrames();
  const page = await browser.newPage();
  const corpus = replayPath ? JSON.parse(fs.readFileSync(replayPath, "utf8")) : null;
  if (corpus && corpus.spec !== specSha) console.log(`warning: corpus is for spec ${corpus.spec}, model is at ${specSha}`);
  const traces = corpus ? corpus.traces : await generate(Number(countArg), Number(seedArg));
  // Per mismatch category: how many traces hit it first, and the shrunk trace (live) or the
  // shortest failing trace cut after the divergence (replay).
  const failures = new Map();
  const counts = { traces: traces.length, calls: 0, compared: 0, agree: 0,
    expected: Object.fromEntries(expectations.active.map((e) => [e.id, 0])), unexpected: 0 };
  for (const { ops, want } of traces) {
    const got = await runInPage(page, ops);
    const c = compare(ops, want, got);
    counts.calls += ops.length;
    counts.agree += c.agree;
    for (const [id, n] of Object.entries(c.expected)) counts.expected[id] += n;
    if (c.bad < 0) {
      counts.compared += c.stopped < 0 ? ops.length : c.stopped + 1;
      continue;
    }
    counts.compared += c.bad + 1;
    counts.unexpected++;
    const key = mismatchKey(ops, want, got);
    const prev = failures.get(key);
    if (replayPath) {
      const end = c.bad + 1;
      const f = { traces: (prev?.traces ?? 0) + 1, ops: ops.slice(0, end), want: want.slice(0, end), got: got.slice(0, end) };
      failures.set(key, !prev || f.ops.length < prev.ops.length ? f : { ...prev, traces: f.traces });
    } else if (prev) {
      prev.traces++;
    } else {
      const small = await shrink(page, ops, key);
      failures.set(key, { traces: 1, ops: small, want: await ask(small), got: await runInPage(page, small) });
    }
  }
  console.log(`${counts.traces} traces, ${counts.calls} operations, ${counts.compared} compared: ` +
    `${counts.agree} agree, ${counts.compared - counts.agree - counts.unexpected} expected divergences, ` +
    `${counts.unexpected} unexpected`);
  for (const [id, n] of Object.entries(counts.expected)) if (n) console.log(`  expected ${String(n).padStart(5)}  ${id}`);
  if (!failures.size) console.log("no unexpected divergences");
  for (const [key, f] of failures) printMismatch(key, f, replayPath ? "shortest failing trace" : "minimal trace");
  if (opts.results) {
    const results = {
      target: kind === "polyfill" ? `polyfill:${implementation.path}` : target,
      implementation,
      browser: { name: "chromium", version: browserVersion, playwright: require("playwright/package.json").version },
      spec: specSha,
      corpus: corpus
        ? { file: path.relative(root, path.resolve(replayPath)), spec: corpus.spec, seed: corpus.seed ?? null, traces: traces.length }
        : { generated: true, seed: Number(seedArg), traces: traces.length },
      date: new Date().toISOString(),
      expectations: expectations.file
        ? { file: expectations.file, applied: expectations.active.map((e) => e.id), skipped: expectations.skipped.map((e) => e.id) }
        : null,
      counts,
      unexpected: [...failures].map(([key, f]) => ({
        key, traces: f.traces, trace: f.ops.map((op, i) => ({ op, model: f.want[i], actual: f.got[i] })),
      })),
    };
    fs.mkdirSync(path.dirname(path.resolve(opts.results)), { recursive: true });
    fs.writeFileSync(opts.results, JSON.stringify(results, null, 2) + "\n");
    console.log(`wrote ${opts.results}`);
  }
  await browser.close();
  servers.forEach((s) => s.close());
  oracle?.stdin.end();
  process.exitCode = failures.size ? 1 : 0;
})();
