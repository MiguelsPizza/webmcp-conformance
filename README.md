# WebMCP conformance in Lean

[![Check](https://github.com/MiguelsPizza/webmcp-conformance/actions/workflows/check.yml/badge.svg)](https://github.com/MiguelsPizza/webmcp-conformance/actions/workflows/check.yml)
[![Docs](https://img.shields.io/badge/docs-model%20%26%20proofs-blue)](https://miguelspizza.github.io/webmcp-conformance/)

[WebMCP](https://webmachinelearning.github.io/webmcp/) lets a web page register tools that an AI agent can call. Each implementation has to work out on its own what the spec prose means.

This repo writes the spec as a Lean 4 program, proves things about that program, and uses it to test implementations. A harness runs the same random sequences of API calls in a browser and in the model, and reports every call where they disagree. So far I've run it against Chrome and the [polyfill](https://github.com/w3c-oss/webmcp-polyfill). The point is to show instead of tell, and let implementers have a real target to match against.

I borrowed the setup from [Cedar](https://github.com/cedar-policy/cedar-spec), which does the same for its policy language. Every definition and theorem is browsable in the [API docs](https://miguelspizza.github.io/webmcp-conformance/) ([`WebMCP.Model`](https://miguelspizza.github.io/webmcp-conformance/WebMCP/Model.html), [`WebMCP.Proofs`](https://miguelspizza.github.io/webmcp-conformance/WebMCP/Proofs.html)).

## What it found

The model is at spec commit `33c77fa` (Dec 23). That draft dropped `document.modelContext` and `getTools()`: a page now lists tools with `new ToolSource(window)` and runs one with the `Tool`'s own `execute()`.

The polyfill, updated to that draft (0.2.2 plus a stack that isn't merged yet, fc01be6), replayed the 1,000 recorded sequences (7,082 calls). It agrees on 6,825 of the 6,885 calls compared, and the other 60 are one known difference. [RESULTS.md](RESULTS.md) has the details and a minimal repro for each finding.

- It rejects an `inputSchema` that doesn't have `"type": "object"` at its root. The draft only asks for JSON that is an object or an array. Chromium and WPT do what the polyfill does, so this is probably the spec's to settle.
- When you abort `execute()`'s signal, it skips the tool's callback. The draft rejects with `AbortError` but still runs the callback. The corpus doesn't hit this one; the [repro](repros/cancel-skips-callback.json) does.
- The draft gives `registerTool()` its options (`signal`, `exposedToOrigins`) as a second argument. Chromium, WPT and the polyfill read them from the tool instead ([#441](https://github.com/webmachinelearning/webmcp/issues/441)). The harness passes them both ways, so it doesn't count this.

I haven't run a browser at this commit. Playwright's bundled Chromium (159) has no `ToolSource` yet.

### Earlier runs

These are from spec commit `7567116`, when tools were registered with `document.modelContext.registerTool()` and run with `executeTool()`. Each implementation replayed 1,000 recorded sequences (6,146 calls).

- Chrome Canary 160 agreed on every call except one spec question that was open then, [#361](https://github.com/webmachinelearning/webmcp/issues/361): should a tool's result come back JSON-encoded (`"hi"`), as the spec said, or as a plain string (`hi`), as Chrome did?
- The polyfill at [PR #25](https://github.com/w3c-oss/webmcp-polyfill/pull/25) (63ddbfd) agreed on 6,123 calls. The other 23 came from two bugs: it checked the "tools" permissions policy after the arguments, and it noticed a name registered twice in one script too late. The policy check is gone from the spec now, and the current polyfill gets the duplicate right.
- Polyfill main (4c01562) also returned plain dictionaries instead of `Tool` objects, and an old `Tool` could run a newer tool that reused its name. PR #25 fixed both.
- Chromium 157 (Playwright's 157.0.8103.78) had #361 plus five places where it still followed an older draft. Canary fixed all five.

I also scored the model against the official web-platform-tests at that API: 89 of WPT's 211 subtests tested things the model covered, and the model agreed with them everywhere except 13 assertions that hinged on #361. WPT hasn't caught up with this draft yet, so [that score](wpt/README.md) is from the model of the old API and can't be rerun against the current one.

## Caveats

The model is my reading of the spec, and nobody else has checked it yet, so the proofs are only as good as that reading. If you know the spec, comparing [`Model.lean`](WebMCP/Model.lean) with the prose would help a lot ([docs/spec-mapping.md](docs/spec-mapping.md) maps each section to its Lean). Passing the tests means an implementation matched the model, not that it's correct.

## Testing your implementation

You don't need Lean. The corpus records the model's expected outcome for every call, so replaying it only takes Node 22 and Playwright:

```
npm install && npx playwright install chromium
node harness/run.cjs chromium --replay corpus/spec-33c77fa.json
```

The first argument is the target:

- `chromium` is Playwright's bundled Chromium, with WebMCP turned on.
- `chromium:<path to a Chrome binary>` is any other Chromium build, such as Canary or your own.
- `polyfill:<path to dist/polyfill.js>` injects the polyfill into Playwright's Chromium.

Here's the output for the polyfill:

```
target polyfill:webmcp-polyfill/dist/polyfill.js, browser 159.0.8154.112, polyfill 0.2.2 at fc01be6
expectations expectations/polyfill.json: 3 apply
1000 traces, 7082 operations, 6885 compared: 6825 agree, 60 expected divergences, 0 unexpected
  expected    45  polyfill-input-schema-type-object
  expected    15  polyfill-input-schema-type-object-first
no unexpected divergences
```

Known divergences live in [`expectations/`](expectations/README.md) per browser family and version, and are counted by id instead of failing the run. Any other mismatch prints the shortest failing sequence with the spec's and the implementation's outcome for each call, and the run exits non-zero. `--results <file>` also saves the run as JSON.

With Lean installed, `node harness/run.cjs <target> [traces] [seed]` generates fresh sequences and shrinks each mismatch to a minimal repro. If you'd rather use your own WPT setup, [`wpt-export/`](wpt-export/README.md) has the single-document findings as ready-made WPT tests.

Firefox and WebKit have no target yet. Playwright can drive Firefox, but the harness only knows how to turn WebMCP on in Chromium. A Firefox target needs a launcher in `harness/run.cjs` that sets the `dom.modelcontext.enabled` pref; [docs/harness.md](docs/harness.md) explains how targets and comparisons work. Firefox's prototype exposes a much earlier API ([RESULTS.md](RESULTS.md#firefox)), so most of the spec isn't there to compare yet.

## Main results

The proofs are in [`WebMCP/Proofs.lean`](WebMCP/Proofs.lean), about the model at spec commit [`33c77fa`](spec/anchors.json). A state is reachable if some sequence of calls gets there from an empty page, in any order the spec allows. A tool is exposed to an origin if it's that origin's own tool or lists the origin in `exposedToOrigins`. Proved about the model:

- In every reachable state, tool names are unique within a document, every registered tool is valid, and every `Tool` object's name, `source` and `origin` match the registration it points to.
- A `ToolSource` only lists tools exposed to the origin of the document that made it, from documents of its one window that are same origin with that document or listed in `fromOrigins`. The list is sorted by name, and empty once the `ToolSource`'s signal is aborted.
- A tool never runs for an origin it isn't exposed to. `Tool.execute()` rejects before the callback runs, also when started alongside other calls.
- `Tool.execute()` runs on behalf of the document whose `ToolSource` listed the `Tool`. That document was only given tools exposed to its origin, so the exposure check `execute()` repeats can't fail: it only rejects for an input it can't serialize or clone, or a registration that is gone.
- A `Tool` whose registration is gone never runs anything again, even if a new tool takes its name.
- The spec's three `Assert` steps can never fail.
- The races described in the spec's notes come out as the notes say: unregistering a tool while it executes, aborting an execution, and a tool that unregisters itself. Calls on one document's tools run in the order they were made.
- The browser agent is only shown tools that have `naturalLanguageProperties`, in documents allowed to use "tool-composition", under ancestors `composedUnderAncestorOrigins` allows.

For Lean readers, here are the central theorem and the exposure check for one awaited call. `run {} ops` is every way the calls `ops` can play out from an empty page, and `Invariant` includes everything in the first bullet. If the registration behind `tool` isn't exposed to the origin of its caller, the document it was created for (`tool.realm`), `execute()` rejects with one of three errors:

```lean
theorem reachable_invariant (ops : List Op) : ∀ p ∈ run {} ops, Invariant p.1

theorem executeTool_not_exposed {s : State} {call k : Nat} {tool : ToolObject}
    (ht : (s.toolObjects[call]?).bind (·[k]?) = some tool) (x : Input)
    (hnot : ∀ d ∈ s.tools, d.id = tool.id →
      toolIsExposed (docOrigin s d.doc) d.exposedOrigins (docOrigin s tool.realm) = false) :
    (executeTool s call k x).2 = .err .typeError ∨
    (executeTool s call k x).2 = .err .dataClone ∨
    (executeTool s call k x).2 = .err .notFound
```

The other theorems are on the [Proofs page](https://miguelspizza.github.io/webmcp-conformance/WebMCP/Proofs.html), each with a docstring saying what it states. [`WebMCP/Examples.lean`](WebMCP/Examples.lean) checks hand-written traces against the outcomes the spec requires.

## Scope

Covered:

- A fixed frame tree of five documents on three origins (`harnessDocs` in [`Model.lean`](WebMCP/Model.lean)), one of them a cross-origin `<iframe>` that doesn't delegate "tool-composition"
- `ToolManager.registerTool()`: Web IDL conversion, validation in spec order, with and without `naturalLanguageProperties`, schemas, annotation hints, `exposedToOrigins`, `composedUnderAncestorOrigins`, unregistration through the signal
- `ToolSource`: what the constructor throws, `fromOrigins`, which documents and tools it lists for the document that made it, the members of each `Tool`, order, and its `signal`
- `Tool.execute()`: the caller it runs for, lookup in the `Tool`'s source document, the exposure check, input, results (through JSON, or structured clone for a tool without `naturalLanguageProperties`) and errors
- `ToolManager.waitForToolsUntil()`: what it throws, and the document's pending tool readiness count
- Which tools the browser agent may be shown ("is exposed to the browser agent"), in the proofs and examples only: nothing a page can call shows it
- Calls started from one script before any is awaited (`Op.concurrent`), including aborting an execution's signal, in every order the spec allows

Not covered yet:

- Events (`change` on a `ToolSource` included), and the callback's own `signal`
- Calls from several documents' scripts at once
- Callbacks that do more than settle or unregister their own tool
- Navigation and unloading, windows other than the frame tree's (openers, popups), opaque origins, other frame trees
- Declarative tools (forms)
- What a browser agent does with tools: observations, "tools ready", and `waitForToolsUntil()`'s timeout

Author-supplied values come from small fixed sets. The header of `Model.lean` lists every simplification.

## Building and checking

Lean 4.36.0 is pinned in [`lean-toolchain`](lean-toolchain), and [elan](https://github.com/leanprover/elan) picks it up. There are no Lake dependencies, so there's no cache to fetch.

```
lake build                             # the model, the proofs and the oracle
lake test                              # the corpus and repros still match the model; no browser
bash .github/spec-update/check.sh      # everything the Check workflow runs, including the axiom check
```

## Layout

| Path | What it is |
|---|---|
| [`WebMCP/Model.lean`](WebMCP/Model.lean) | The model; each definition cites the spec algorithm it transcribes |
| [`WebMCP/Proofs.lean`](WebMCP/Proofs.lean), [`WebMCP/Examples.lean`](WebMCP/Examples.lean) | The proofs, and hand-written traces with the outcomes the spec requires |
| [`WebMCP/Oracle.lean`](WebMCP/Oracle.lean), [`Main.lean`](Main.lean), [`ReplayTest.lean`](ReplayTest.lean) | The oracle (JSON traces in, the spec's outcomes out) and `lake test` |
| [`harness/`](harness/run.cjs), [`corpus/`](corpus/README.md), [`expectations/`](expectations/README.md), [`results/`](results/README.md) | The harness, the recorded sequences, known divergences per target, and generated run results |
| [`repros/`](repros), [`wpt-export/`](wpt-export/README.md), [`wpt/`](wpt/README.md) | One minimal trace per finding, the same as WPT tests, and the model scored against web-platform-tests |
| [`spec/anchors.json`](spec/anchors.json), [`tools/`](tools) | The spec commit modelled and a hash of each cited passage, and the scripts that check them |
| [`docs/`](docs) | [Reading the model without Lean](docs/reading-lean.md), [the harness](docs/harness.md), [maintaining the model and docs](docs/maintaining.md) |
| [`docbuild/`](docbuild) | The doc-gen4 build behind the API docs |

Feedback very welcome, especially if you spot a place where the model and the spec disagree.

## License

[MIT](LICENSE)
