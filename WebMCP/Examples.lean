import WebMCP.Model

/-!
# Worked examples

Hand-written traces with the outcomes the spec requires, checked when the library builds.
A change to an algorithm in the model has to update the readable examples it affects.
Each example starts with a short name in backticks, which the spec mapping
(`docs/spec-mapping.md`) refers to.
-/
namespace WebMCP.Examples

/-- A tool with every optional member omitted, so without `naturalLanguageProperties`. -/
def tool (name : String) (b : Behavior := .echo) : ToolManagerTool :=
  { name, naturalLanguageProperties := none, behavior := b }

/-- A `naturalLanguageProperties` with every optional member omitted. -/
def props : NaturalLanguageProperties :=
  { title := none, description := some "d", inputSchema := .object, outputSchema := .object,
    annotations := none }

/-- A tool with these `naturalLanguageProperties`. -/
def described (name : String) (p : NaturalLanguageProperties := props) : ToolManagerTool :=
  { name, naturalLanguageProperties := some p, behavior := .echo }

/-- Outcomes of running `ops` from an empty page, as the harness prints them: one per
    operation, or `any:[...]` where the spec allows several. -/
def outcomes (ops : List Op) : List String :=
  (explore [{}] ops).map renderSet

-- `listed-and-runs`: a tool registered without `naturalLanguageProperties` is listed and runs;
-- its title and description are exposed as "" and its schemas and annotations as null.
#guard outcomes [.register (tool "a") none, .getTools, .execute 0 0 (.obj 3)] ==
  ["ok", "tools:a|||null|null|null", "result:{\"n\":3}"]

-- `natural-language-properties`: with `naturalLanguageProperties`, the `Tool` exposes them; an
-- omitted title is exposed as "" and omitted annotations as null.
#guard outcomes [.register (described "a") none,
    .register (described "b" { props with title := some "T", annotations := some {} }) none,
    .getTools] ==
  ["ok", "ok", "tools:a||d|{\"type\":\"object\"}|{\"type\":\"object\"}|null;" ++
    "b|T|d|{\"type\":\"object\"}|{\"type\":\"object\"}|" ++
    "{\"readOnlyHint\":false,\"untrustedContentHint\":false,\"consequentialHint\":false," ++
    "\"debugging\":false}"]

-- `unregistration-execution-race`, the spec's own example: an old `Tool` must not run the tool
-- re-registered under its name.
#guard outcomes [.register (tool "a") (some 0), .getTools, .abort 0, .register (tool "a") none,
    .execute 0 0 (.obj 10)] ==
  ["ok", "tools:a|||null|null|null", "ok", "ok", "err:NotFoundError"]

-- `validation-order`: a duplicate name is reported before an invalid one, and Web IDL
-- conversion failures before both: a schema that is not an object, or a required member of
-- `naturalLanguageProperties` that is missing.
#guard outcomes [.register (tool "a") none, .register (tool "a") none,
    .register (described "a" { props with inputSchema := .nonObject }) none,
    .register (described "a" { props with outputSchema := .absent }) none,
    .register (described "é" { props with description := some "" }) none] ==
  ["ok", "err:InvalidStateError", "err:TypeError", "err:TypeError", "err:InvalidStateError"]

-- `schema-before-signal`: schema serialization errors come before an already-aborted signal.
#guard outcomes [.abort 1,
    .register (described "a" { props with outputSchema := .unserializable }) (some 1)] ==
  ["ok", "err:TypeError"]

-- `non-object-schema`: a schema whose JSON is not an object or an array is rejected with a
-- `TypeError`, after the empty description. An array is an Object, so it registers.
#guard outcomes [
    .register (described "a" { props with description := some "", inputSchema := .toJSONNumber }) none,
    .register (described "a" { props with inputSchema := .toJSONNumber }) none,
    .register (described "a" { props with outputSchema := .toJSONNull }) none,
    .register (described "a" { props with inputSchema := .toJSONArray }) none, .getTools] ==
  ["err:InvalidStateError", "err:TypeError", "err:TypeError", "ok",
   "tools:a||d|[]|{\"type\":\"object\"}|null"]

-- `abort-before-await`: aborting the signal before awaiting registerTool() rejects it, and the
-- tool is gone.
#guard outcomes [.registerAbortSync (tool "a") 2, .getTools] == ["err:AbortError", "tools:"]

-- `names`: 128 characters is the limit, and only ASCII alphanumerics, "_", "-" and "." count.
#guard outcomes [.register (tool ("".pushn 'x' 128)) none,
    .register (tool ("".pushn 'y' 129)) none, .register (tool "é") none] ==
  ["ok", "err:InvalidStateError", "err:InvalidStateError"]

-- `results`: results are serialized to JSON, and undefined cannot be. An input whose JSON is
-- not an object or an array is rejected with a `TypeError` before the tool is looked up.
#guard outcomes [.register (tool "t" .returnText) none, .register (tool "u" .returnUndefined) none,
    .getTools, .execute 0 0 .omitted, .execute 0 1 .undefined, .execute 0 0 .toJSONNumber,
    .execute 0 0 .null] ==
  ["ok", "ok", "tools:t|||null|null|null;u|||null|null|null", "result:\"hi\"",
   "err:OperationError", "err:TypeError", "err:TypeError"]

-- `array-input`: an input whose `toJSON()` returns an array is an Object, so the tool gets it.
#guard outcomes [.register (tool "e") none, .register (tool "k" .keys) none, .getTools,
    .execute 0 0 .toJSONArray, .execute 0 1 .toJSONArray] ==
  ["ok", "ok", "tools:e|||null|null|null;k|||null|null|null", "result:[7]", "result:[\"0\"]"]

-- `sorted`: getTools() sorts by code unit, so upper case comes first, and exposes schemas after
-- toJSON().
#guard outcomes [.register (described "b" { props with inputSchema := .viaToJSON }) none,
    .register (tool "B") none, .getTools] ==
  ["ok", "ok", "tools:B|||null|null|null;b||d|{\"type\":\"string\"}|{\"type\":\"object\"}|null"]

/-! ### Frames and origins

Documents are numbered as in `harnessDocs`: 0 and 1 share origin 0, 2 has origin 2, and 3 and 4
have origin 1, where 4's `<iframe>` doesn't delegate "tools". -/

-- `two-sided-opt-in`, the spec's own example: a cross-origin frame exposes a tool to its
-- parent's origin, and the parent sees it only once it also asks for that origin.
#guard outcomes [.register (tool "chart") none [.origin 0] 3, .getTools [] 0,
    .getTools [.origin 1] 0, .execute 1 0 (.obj 1)] ==
  ["ok", "tools:", "tools:chart|||null|null|null@3", "result:{\"n\":1}"]

-- `provider-opt-in`: asking for an origin is not enough; the tool must be exposed to the
-- caller's origin too. A URL with a path names its origin.
#guard outcomes [.register (tool "w") none [] 3, .register (tool "v") none [.withPath 2] 3,
    .getTools [.origin 1] 0, .getTools [.origin 1] 2] ==
  ["ok", "ok", "tools:", "tools:v|||null|null|null@3"]

-- `same-origin-frames`: same-origin documents see each other's tools without asking. Each
-- document has its own tool map, so names repeat across documents, in tree order.
#guard outcomes [.register (tool "a") none [] 1, .register (tool "a") none [] 0,
    .register (tool "b") none [] 0, .getTools [] 0, .getTools [] 2] ==
  ["ok", "ok", "ok", "tools:a|||null|null|null;a|||null|null|null@1;b|||null|null|null",
   "tools:"]

-- `not-allowed`: a cross-origin frame whose `<iframe>` doesn't delegate "tools" can't use the
-- API, and Web IDL conversion still comes first.
#guard outcomes [.register (tool "a") none [] 4,
    .register (described "a" { props with description := none }) none [] 4, .getTools [] 4] ==
  ["err:NotAllowedError", "err:TypeError", "err:NotAllowedError"]

-- `security`: `exposedTo` and `fromOrigins` entries must be potentially trustworthy origins.
-- The `exposedTo` check comes after the signal check.
#guard outcomes [.register (tool "a") none [.origin 0, .insecure] 0, .abort 0,
    .register (tool "a") (some 0) [.invalid] 0, .getTools [.invalid] 0, .getTools [.insecure] 4] ==
  ["err:SecurityError", "ok", "err:AbortError", "err:SecurityError", "err:NotAllowedError"]

-- `execute-exposure`: `Tool.execute()` runs the tool on behalf of the document whose
-- `getTools()` returned the `Tool`, and checks exposure again against that document's origin. A
-- document of an origin the tool isn't exposed to never gets a `Tool` for it.
#guard outcomes [.register (tool "chart") none [.origin 0] 3, .getTools [.origin 1] 0,
    .getTools [.origin 1] 2, .execute 0 0 (.obj 2)] ==
  ["ok", "tools:chart|||null|null|null@3", "tools:", "result:{\"n\":2}"]

/-! ### Calls in flight at the same time

`Op.concurrent` starts its actions from one script without awaiting them. `allOf` is how the
harness prints their outcomes, and `anyOf` a set of outcomes the spec allows. -/

/-- The outcomes of an `Op.concurrent`'s actions, as the harness prints them. -/
def allOf (l : List String) : String := "all:" ++ jsonArray l

/-- Outcomes the spec allows for one operation, any one of which is right. -/
def anyOf (l : List String) : String := "any:" ++ jsonArray l

/-- `a`, as `getTools()` shows it. -/
def viewA : String := "tools:a|||null|null|null"

-- `concurrent-unregistration-execution-race`, the spec's own example with the calls in flight
-- together: `execute()` on the old `Tool`, then unregistering it and registering a new `a`
-- in the same script. The execution can't run the new tool in any order; the new `a` is
-- registered afterwards.
#guard outcomes [.register (tool "a") (some 0), .getTools,
    .concurrent [.execute 0 0 (.obj 10) .none, .abort 0, .register (tool "a") none []], .getTools] ==
  ["ok", viewA, allOf ["err:NotFoundError", "ok", "ok"], viewA]

-- `getTools-race`: `getTools()` reads the tool maps in parallel, so it may see the state at any
-- point after its call. `registerTool()` adds its tool synchronously, so a `getTools()` started
-- after it can't miss it until the abort, and the abort rejects the registration first.
#guard outcomes [.concurrent [.register (tool "a") (some 0) [], .getTools [], .abort 0]] ==
  [anyOf [allOf ["err:AbortError", viewA, "ok"], allOf ["err:AbortError", "tools:", "ok"]]]
#guard outcomes [.concurrent [.getTools [], .register (tool "a") none []]] ==
  [anyOf [allOf ["tools:", "ok"], allOf [viewA, "ok"]]]

-- `self-unregistration`: a tool whose callback unregisters it still completes, and is gone
-- afterwards. A `getTools()` in flight may see it before or after.
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .getTools, .execute 0 0 (.obj 1),
    .getTools] ==
  ["ok", viewA, "result:{\"n\":1}", "tools:"]
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .getTools,
    .concurrent [.execute 0 0 (.obj 1) .none, .getTools []]] ==
  ["ok", viewA, anyOf [allOf ["result:{\"n\":1}", viewA], allOf ["result:{\"n\":1}", "tools:"]]]

-- `execution-order`: the tool execute steps of two calls are queued from separate parallel
-- steps, so either may run first; the second finds the tool gone.
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .getTools,
    .concurrent [.execute 0 0 (.obj 1) .none, .execute 0 0 (.obj 2) .none]] ==
  ["ok", viewA, anyOf [allOf ["result:{\"n\":1}", "err:NotFoundError"],
    allOf ["err:NotFoundError", "result:{\"n\":2}"]]]

-- `register-resolve-race`: a callback that aborts a registration signal may run before or
-- after the task that resolves a registration made with it in the same script.
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .getTools,
    .concurrent [.execute 0 0 (.obj 1) .none, .register (tool "b") (some 0) []]] ==
  ["ok", viewA, anyOf [allOf ["result:{\"n\":1}", "ok"],
    allOf ["result:{\"n\":1}", "err:AbortError"]]]

-- `pending-execution-removal-race`: aborting an execution's signal rejects it at once, though
-- the callback still runs (here it unregisters its tool). A signal aborted before the call
-- rejects it before anything runs; one given to a call that already failed changes nothing.
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .getTools,
    .concurrent [.execute 0 0 (.obj 1) .live, .cancel 0], .getTools] ==
  ["ok", viewA, allOf ["err:AbortError", "ok"], "tools:"]
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .getTools,
    .concurrent [.execute 0 0 (.obj 1) .aborted, .execute 0 0 .unserializable .live, .cancel 1],
    .getTools] ==
  ["ok", viewA, allOf ["err:AbortError", "err:TypeError", "ok"], viewA]

-- `wait-for-tools`: `waitForToolsUntil()` returns in a document allowed to use "tools", and
-- leaves the tools it lists alone. In the cross-origin `<iframe>` without `allow="tools"` it
-- throws, and a rejected promise passed to it then goes unhandled. With no argument, Web IDL
-- throws a TypeError first.
#guard outcomes [.register (tool "a") none, .waitForToolsUntil .pending, .getTools,
    .waitForToolsUntil .rejected 4, .waitForToolsUntil .fulfilled 4, .waitForToolsUntil .missing 4] ==
  ["ok", "returned", "tools:a|||null|null|null", "threw:err:NotAllowedError+unhandledrejection",
   "threw:err:NotAllowedError", "threw:err:TypeError"]

end WebMCP.Examples
