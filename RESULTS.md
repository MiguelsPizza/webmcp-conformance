# Results

## Spec 33c77fa

The model is at spec 33c77fa (2026-12-23): `window.toolManager`, `ToolSource` in place of `getTools()`, results through JSON or structured clone, `ToolExecutionError`, and no permissions-policy gate on the API. The corpus `corpus/spec-33c77fa.json` has 1,000 sequences and 7,082 calls.

| Implementation | Result | Source |
|---|---|---|
| Polyfill 0.2.2 updated to this draft (fc01be6, not merged yet) | Agrees on 6,825 of the 6,885 calls compared. The other 60 are the input schema rule below | generated: [replay](results/polyfill-33c77fa-fc01be6.json), 2026-12-29, Playwright's Chromium 159.0.8154.112 |
| Chromium | Not run. Playwright's bundled Chromium 159 has no `ToolSource` | |

1. **`inputSchema` must have `"type": "object"` at its root.** The polyfill rejects any other `inputSchema` with `TypeError`; the corpus has ones whose `toJSON()` returns `[]`. The draft's "serialize a tool schema" only asks for JSON that is an object or an array. Chromium and WPT do what the polyfill does, following MCP, and the polyfill's TESTING.md lists it. *Possibly a spec issue.* Repro: [`input-schema-type-object`](repros/input-schema-type-object.json). Expected as `polyfill-input-schema-type-object` (45 calls; the tool isn't registered, so the trace's comparison ends there) and `polyfill-input-schema-type-object-first` (15 calls where the draft rejects anyway, with the `AbortError` or `SecurityError` it checks after the schemas).
2. **Aborting `execute()`'s signal stops the tool's callback.** The draft rejects the promise with `AbortError`, but the queued "tool execute steps" still run the callback. The polyfill skips it, and its TESTING.md lists that. It shows only through what the callback does. The corpus doesn't hit it; the repro does. *Implementation bug*, known. Repro: [`cancel-skips-callback`](repros/cancel-skips-callback.json). Expected as `polyfill-cancel-skips-callback`.
3. **`registerTool()`'s options.** The draft's text takes `signal`, `exposedToOrigins` and `composedUnderAncestorOrigins` in a second argument. Chromium, WPT and the polyfill read them from the tool ([webmcp#441](https://github.com/webmachinelearning/webmcp/issues/441)). The harness passes them both ways, so no call counts against this.

Everything else agrees: validation order, the members a `Tool` exposes, which frames' tools a `ToolSource` lists for each `fromOrigins`, `SecurityError` and `InvalidStateError` from the constructor, the exposure check in `execute()`, JSON and cloned results, `ToolExecutionError`, stale `Tool`s, and calls in flight together (110 of the 743 `concurrent` operations have several allowed outcomes).

The exported WPT tests for these repros are in [`wpt-export/`](wpt-export/README.md).

## Earlier runs

Everything below is from the old API (`document.modelContext.registerTool()`, `getTools()`, `executeTool()`), kept as a record. The repros it links have since been rewritten for the current API, and the two about the "tools" permissions policy are gone with the policy check.

Model at spec 14b6d53. Every target ran the recorded corpus `corpus/spec-14b6d53.json` (1,000 sequences and 6,146 calls; 489 sequences make calls outside the top-level document of the five-document frame tree, and 450 have calls in flight together) with `--replay`. The polyfill and Playwright's Chromium also ran 1,000 fresh traces live (seed 1), with shrinking; those live runs predate the frame tree and `concurrent` operations, so they cover one document only. Traces are the shortest or shrunk repros the harness found. Each finding below has a minimal repro in [`repros/`](repros).

Rows marked *generated* come from the results files in [`results/`](results), written by the harness with Playwright 1.63.0 (replays on 2026-11-23, live runs on 2026-11-22):

```
node harness/run.cjs <target> --replay corpus/spec-14b6d53.json --results results/<label>.json
```

The harness applies the expected divergences in [`expectations/`](expectations) for the target's family and version: counted under their ids, not failures. Rows marked *hand run* are from earlier runs on real Chrome builds (`chromium:<path to the Chrome binary>`) that weren't available to regenerate.

| Implementation | Result | Source |
|---|---|---|
| Polyfill [PR #25](https://github.com/w3c-oss/webmcp-polyfill/pull/25) (63ddbfd) | Agrees on 6,123 of 6,146 calls and on 6,443 live; the other 23 are 2 expected divergences, both `implementation-bug` (3 and 4 below) | generated: [replay](results/polyfill-pr25-63ddbfd.json), [live](results/polyfill-pr25-63ddbfd-live.json) |
| Chrome Canary 160.0.8177.0, WebMCP flag on | Agrees on every call except the open spec question [#361](https://github.com/webmachinelearning/webmcp/issues/361) (154 `executeTool()` result strings, all matching the #361 expectations) | hand run |
| Polyfill main (4c01562) | 2 divergences fixed by PR #25: 775 `getTools()` results with `undefined` members and no `source` (expected, `implementation-lag`), and 3 traces with the stale handle. Plus 3 more it shares with PR #25 (expected) | generated: [replay](results/polyfill-main-4c01562.json), [live](results/polyfill-main-4c01562-live.json) |
| Chromium 157.0.8103.78 (Playwright 1.63.0's bundled build), WebMCP flag on | #361 (132 calls) plus 5 other root causes, all fixed in Canary, and an intermittent hang in one frame: 5,487 of 6,146 calls compared, 4,398 agree, 892 expected divergences, 197 traces with an unexpected one | generated: [replay](results/chromium-157.0.8103.78.json), [live](results/chromium-157.0.8103.78-live.json) |
| Chrome 157.0.8103.80, WebMCP flag on | #361 plus root causes 1, 2, 3 and 5 below, all fixed in Canary | hand run |
| Firefox | Not run. Its implementation exposes an earlier, different API (below). | |

Per-id counts count each action of a `concurrent` operation, so they can sum to more than the calls.

The exported WPT tests for these findings, and how each target does on them, are in [`wpt-export/`](wpt-export/README.md).

## waitForToolsUntil()

Added 2026-11-27 for spec 47e2b99 ([#373](https://github.com/webmachinelearning/webmcp/pull/373)); the model is now at 7567116, where [#400](https://github.com/webmachinelearning/webmcp/pull/400) turned the pending promises into a count, which changes nothing a page can see. The corpus `corpus/spec-7567116.json` is the old one plus 726 `waitForToolsUntil()` calls, drawn from their own random stream so the other 6,146 calls and their outcomes didn't change. The rows above predate it.

| Implementation | Result | Source |
|---|---|---|
| Polyfill [PR #31](https://github.com/w3c-oss/webmcp-polyfill/pull/31) (8496d4d) | Agrees on 6,658 of 6,872 calls and on 6,568 of 6,808 live (seed 11). The rest are the two `registerTool()` bugs below and one new one: 191 `waitForToolsUntil()` calls in the cross-origin frame without `allow="tools"` | generated: [replay](results/polyfill-pr31-8496d4d.json), [live](results/polyfill-pr31-8496d4d-live.json) |
| Polyfill [PR #30](https://github.com/w3c-oss/webmcp-polyfill/pull/30) (dd568b4) | Same as PR #31 | replayed, not saved |
| Polyfill 0.2.1, main (df7983e), with PR #30 merged | Same as PR #31 | generated: [replay](results/polyfill-main-df7983e.json) |
| Chromium 157.0.8103.78 | No `waitForToolsUntil()` yet, expected as `chromium-157-no-waitForToolsUntil` | replayed, not saved |

**In a cross-origin frame without "tools", `waitForToolsUntil()` returns instead of throwing** (PR #30 and #31). The spec throws `NotAllowedError`, and since nothing then reacts to the promise, a rejected one is reported as unhandled. The polyfill's method is synchronous and it only learns a cross-origin frame's policy by asking the parent, so it throws only when it can tell locally. Its TESTING.md already lists this. Everything else matches: `TypeError` with no argument in every frame, and no unhandled rejection when the call returns. The frame tree has no same-origin frame that isn't allowed, so the polyfill's own `NotAllowedError` path isn't exercised. *Implementation bug*, known. Expected as `polyfill-waitForToolsUntil-cross-origin-policy`.

PR #31 also rejects tool descriptions that are only ASCII whitespace. That follows the open spec PR [#393](https://github.com/webmachinelearning/webmcp/pull/393), not the current spec, so the model still accepts them. The corpus has no whitespace-only descriptions, so it doesn't show up there; a hand-made trace with `" \t\n"` does.

## Polyfill

1. **`getTools()` returns dictionaries, not `Tool` objects.** Absent `inputSchema`, `outputSchema` and `annotations` come back `undefined` where a `Tool` exposes `null`. *Lagging the spec* ([#348](https://github.com/webmachinelearning/webmcp/pull/348)), fixed by PR #25. Repro: [`absent-members-null`](repros/absent-members-null.json). Listed in [`expectations/polyfill.json`](expectations/polyfill.json) for versions below 0.2.0, so the run goes on to find the next one.
2. **Stale handle runs the re-registered tool.** Register `a` with a signal, take it from `getTools()`, abort, register a new `a`, then execute the old `Tool`. The spec rejects with `NotFoundError`, but the polyfill runs the new tool, because it looks tools up by name. *Lagging the spec* (#348), fixed by PR #25. Repro: [`stale-handle`](repros/stale-handle.json). It's rare in random traces: 3 corpus traces, and none of the 1,000 live ones. The same happens when `executeTool()` is started and the tool is unregistered and re-registered in the same script.
3. **Permissions policy is checked after the arguments** (main and PR #25). In a frame whose `<iframe>` doesn't delegate "tools", `registerTool()` with an invalid name, description, schema or `exposedTo`, or an aborted signal, rejects with that argument's error. The spec checks "allowed to use" right after Web IDL conversion and rejects with `NotAllowedError`. Chromium 157 agrees with the spec. *Implementation bug.* Expected as `polyfill-policy-checked-after-arguments` (21 calls).
4. **Duplicate names are found too late within one script** (main and PR #25). The spec adds a tool to the tool map before `registerTool()` returns, so a second registration with the same name from the same script rejects with `InvalidStateError`. The polyfill finds the duplicate only later, so its signal check or schema serialization rejects first, with `AbortError` or `TypeError`. Awaiting each call hides it. Chromium 157 agrees with the spec. *Implementation bug.* Repro: [`duplicate-name-checked-late`](repros/duplicate-name-checked-late.json). Expected as `polyfill-duplicate-name-checked-late` (2 calls).
5. **Aborting `executeTool()`'s signal stops the tool's callback** (main and PR #25). The spec rejects the promise with `AbortError` and cancels in parallel, but nothing stops the queued "tool execute steps", so in every order the spec allows, the callback still runs. Chromium 157 runs it. It shows only through what the callback does: in the repro the callback unregisters its own tool, so the last `getTools()` shows whether it ran. *Possibly a spec issue*: the spec may not mean the callback to run. Repro: [`cancel-skips-callback`](repros/cancel-skips-callback.json). The states differ afterwards, so the expectation `polyfill-cancel-skips-callback` has `stop`, ending the trace's comparison (2 corpus traces in main, none in PR #25).

Cross-origin exposure itself agrees in both builds: which frames' tools `getTools()` returns for each `fromOrigins`, which tools `exposedTo` hides, `SecurityError` for bad origins, `NotAllowedError` without `allow="tools"`, and `executeTool()`'s exposure check.

## Chrome Canary 160

**Result strings aren't JSON-encoded, and `undefined` isn't rejected.** A tool resolving with `"hi"` gives `hi` instead of `"hi"`, one resolving with `""` gives `Operation succeeded` instead of `""`, and one resolving with `undefined` gives `undefined` instead of rejecting with `OperationError`. This is deliberate in Chromium (`ToolFunctionFinishedCallback` in `third_party/blink/renderer/core/script_tools/model_context.cc` stringifies primitives). *Open spec question*: spec issue #361 records this exact disagreement and notes WPT follows Chrome. Three WPT tests assert Chromium's behaviour (listed in [`wpt-export/README.md`](wpt-export/README.md#the-361-tests)). Repros: [`361-string-result`](repros/361-string-result.json), [`361-empty-string-result`](repros/361-empty-string-result.json), [`361-undefined-result`](repros/361-undefined-result.json); expectations: the three `361-*` entries in [`expectations/chromium.json`](expectations/chromium.json).

Everything else in the slice matches, including the new checks: Web IDL conversion failures before the spec steps, the members `getTools()` exposes (title, schemas after `toJSON()`, annotations with defaults), `DataError` for non-object input, and aborting a registration before its promise settles.

## Chromium 157

Measured on Playwright's bundled 157.0.8103.78. The hand run on Chrome 157.0.8103.80 found all but root cause 4. Besides #361:

1. **No `outputSchema`, and `undefined` for absent members.** `getTools()` `Tool`s have no `outputSchema`, and an absent `inputSchema` or `annotations` reads `undefined` instead of `null`. Annotations that were given are exposed, with defaults filled in (the earlier hand-written analysis said annotations were missing altogether; that only holds when none were given). *Version lag*, fixed in Canary. Repros: [`outputschema-annotations-exposed`](repros/outputschema-annotations-exposed.json), [`absent-members-null`](repros/absent-members-null.json). Expected as `chromium-157-tool-members` (657 calls).
2. **`outputSchema` isn't validated.** An unserializable or non-object `outputSchema` registers fine instead of throwing `TypeError`. That also shows up as `AbortError` or `InvalidStateError` where the spec's `TypeError` comes first. *Version lag*, fixed in Canary. Repro: [`outputschema-validated`](repros/outputschema-validated.json). Not an expectation, because it leaves an extra tool registered: 179 of the 197 unexpected traces.
3. **`UnknownError` instead of `OperationError` / `NotFoundError`** for a rejected tool and an unregistered tool. The spec switched to specific exceptions in [#339](https://github.com/webmachinelearning/webmcp/pull/339). *Version lag*, fixed in Canary. Repros: [`unknownerror-rejected-callback`](repros/unknownerror-rejected-callback.json), [`unknownerror-unregistered-tool`](repros/unknownerror-unregistered-tool.json). Expected as `chromium-157-unknownerror-*` (101 and 51 calls).
4. **`UnknownError` instead of `DataError`** for input whose JSON serialization isn't an object. The hand run missed this one; the generated run finds it in 14 corpus traces. *Version lag*, fixed in Canary (which gives `DataError`, above). Repro: [`dataerror-non-object-input`](repros/dataerror-non-object-input.json).
5. **Stale handle runs the re-registered tool**, as in the polyfill above. *Version lag*, fixed in Canary. Repro: [`stale-handle`](repros/stale-handle.json).

6. **`getTools()` and `registerTool()` sometimes never settle in a same-origin `<iframe>` that embeds a cross-origin frame** (document 1 of the frame tree). In the corpus replay, 1 call timed out after 5 seconds. Out of 100 fresh page loads, `[{"op":"getTools","fromOrigins":[],"doc":1}]` timed out about 5 times; documents 0, 2 and 3 never did. Not reduced further, and not an expectation, since a timeout leaves the states unknown.

`Tool`s also have no `source` (Chromium 157 returns a dictionary with `window` instead), so tools from other frames print as `@undefined`; that is part of the `chromium-157-tool-members` expectation. Where the version lag doesn't hide it, Chromium 157 agrees on the frame tree and on calls in flight: the 34 `concurrent` traces with an unexpected divergence are all root cause 2.

The 1 and 3 expectations are scoped to versions below 160, so they don't hide a regression in a current build.

## Firefox

Firefox has a prototype behind `dom.modelcontext.enabled` ([bug 2018306](https://bugzilla.mozilla.org/show_bug.cgi?id=2018306)). Its WebIDL on `main` (163.0a1) is an earlier API:

- it's on `navigator.modelContext` only
- `registerTool()` is synchronous and takes no options (no `signal`, no `exposedTo`)
- it has `unregisterTool(name)`
- the only discovery and execution calls are test-only `getTools()` and `invokeTool(name, input)` behind `dom.modelcontext.testing.enabled`

So most of the current spec isn't there to compare yet. An adapter could map the shared parts (name validation, duplicates, execution outcomes by name), but tool-id semantics can't be expressed through it.

## Reproducing a finding

Each file in [`repros/`](repros) is one minimal trace in the corpus format, with a `comment` giving what it shows, the spec anchors, the model's outcomes and each implementation's. Run one against an implementation, or get the model's outcomes from the oracle:

```
$ node harness/run.cjs <target> --replay repros/stale-handle.json
$ node -e 'console.log(JSON.stringify(require("./repros/stale-handle.json").traces[0].ops))' | .lake/build/bin/oracle
["ok","tools:a||d|{\"type\":\"object\"}|{\"type\":\"object\"}|null","ok","ok","err:NotFoundError"]
```

`lake test` checks that every repro's recorded outcomes are still the model's. The trace format is in [`corpus/README.md`](corpus/README.md). The repros with `concurrent` operations (`duplicate-name-checked-late`, `cancel-skips-callback`) have no WPT export, since `tools/export-wpt.cjs` writes single-document tests of awaited calls only.
