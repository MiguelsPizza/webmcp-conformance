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
def described (name : String) (p : NaturalLanguageProperties := props) (b : Behavior := .echo) :
    ToolManagerTool :=
  { name, naturalLanguageProperties := some p, behavior := b }

/-- `exposedToOrigins` alone. -/
def exposedTo (l : List OriginArg) : Exposure := { exposedToOrigins := l }

/-- `composedUnderAncestorOrigins` alone. -/
def composedUnder (l : List OriginArg) : Exposure := { composedUnderAncestorOrigins := l }

/-- Outcomes of running `ops` from an empty page, as the harness prints them: one per
    operation, or `any:[...]` where the spec allows several. -/
def outcomes (ops : List Op) : List String :=
  (explore [{}] ops).map renderSet

/-- `a`, a tool without `naturalLanguageProperties`, as a `ToolSource` of its own document
    shows it. -/
def viewA : String := "tools:a|||null|null|null"

-- `listed-and-runs`: a tool registered without `naturalLanguageProperties` is listed and runs;
-- its title and description are exposed as "" and its schemas and annotations as null.
#guard outcomes [.register (tool "a") none, .toolSource 0, .execute 0 0 (.obj 3)] ==
  ["ok", viewA, "result:{\"n\":3}"]

-- `natural-language-properties`: with `naturalLanguageProperties`, the `Tool` exposes them; an
-- omitted title is exposed as "" and omitted annotations as null. Omitted hints are "unknown".
#guard outcomes [.register (described "a") none,
    .register (described "b" { props with title := some "T", annotations := some {} }) none,
    .toolSource 0] ==
  ["ok", "ok", "tools:a||d|{\"type\":\"object\"}|{\"type\":\"object\"}|null;" ++
    "b|T|d|{\"type\":\"object\"}|{\"type\":\"object\"}|" ++
    "{\"effectHint\":\"unknown\",\"outputTrustHint\":\"unknown\",\"audienceHint\":\"unknown\"}"]

/-- Annotations with two of the three hints given. -/
def hints : Annotations := { effect := "consequential", audience := "developer" }

-- `annotations`: the hints are enumerations, so Web IDL rejects any other string, before every
-- step of `registerTool()` (here, before the duplicate name).
#guard outcomes [
    .register (described "a" { props with annotations := some hints }) none,
    .register (described "a" { props with annotations := some { effect := "readOnly" } }) none,
    .toolSource 0] ==
  ["ok", "err:TypeError", "tools:a||d|{\"type\":\"object\"}|{\"type\":\"object\"}|" ++
    "{\"effectHint\":\"consequential\",\"outputTrustHint\":\"unknown\"," ++
    "\"audienceHint\":\"developer\"}"]

-- `unregistration-execution-race`, the spec's own example: an old `Tool` must not run the tool
-- re-registered under its name.
#guard outcomes [.register (tool "a") (some 0), .toolSource 0, .abort 0,
    .register (tool "a") none, .execute 0 0 (.obj 10)] ==
  ["ok", viewA, "ok", "ok", "err:NotFoundError"]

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
    .register (described "a" { props with inputSchema := .toJSONArray }) none, .toolSource 0] ==
  ["err:InvalidStateError", "err:TypeError", "err:TypeError", "ok",
   "tools:a||d|[]|{\"type\":\"object\"}|null"]

-- `abort-before-await`: aborting the signal before awaiting registerTool() rejects it, and the
-- tool is gone.
#guard outcomes [.registerAbortSync (tool "a") 2, .toolSource 0] == ["err:AbortError", "tools:"]

-- `names`: 128 characters is the limit, and only ASCII alphanumerics, "_", "-" and "." count.
#guard outcomes [.register (tool ("".pushn 'x' 128)) none,
    .register (tool ("".pushn 'y' 129)) none, .register (tool "é") none] ==
  ["ok", "err:InvalidStateError", "err:InvalidStateError"]

-- `json-results`: a tool with `naturalLanguageProperties` gets a JSON copy of its input and
-- its caller a JSON copy of the result, as a value. undefined becomes null; a cycle or a
-- function can't be serialized. An input whose JSON is not an object or an array is rejected
-- with a `TypeError` before the tool is looked up.
#guard outcomes [.register (described "c" props .returnCyclic) none,
    .register (described "f" props .returnFunction) none,
    .register (described "t" props .returnText) none,
    .register (described "u" props .returnUndefined) none, .toolSource 0,
    .execute 0 2 .omitted, .execute 0 3 .undefined, .execute 0 0 (.obj 1), .execute 0 1 (.obj 1),
    .execute 0 2 .toJSONNumber, .execute 0 2 .cyclic, .execute 0 2 .null] ==
  ["ok", "ok", "ok", "ok",
   "tools:" ++ ";".intercalate (["c", "f", "t", "u"].map
     (· ++ "||d|{\"type\":\"object\"}|{\"type\":\"object\"}|null")),
   "result:\"hi\"", "result:null", "err:OperationError", "err:OperationError",
   "err:TypeError", "err:TypeError", "err:TypeError"]

-- `cloned-results`: a tool without `naturalLanguageProperties` gets a structured clone of its
-- input and its caller a structured clone of the result. A cycle survives both ways and
-- undefined stays undefined; a function can't be cloned, as an input (`DataCloneError`, and a
-- `toJSON()` method is one) or as a result (`OperationError`).
#guard outcomes [.register (tool "c" .returnCyclic) none, .register (tool "e") none,
    .register (tool "f" .returnFunction) none, .register (tool "k" .keys) none,
    .register (tool "u" .returnUndefined) none, .toolSource 0,
    .execute 0 1 .cyclic, .execute 0 3 .cyclic, .execute 0 4 (.obj 1), .execute 0 0 (.obj 1),
    .execute 0 2 (.obj 1), .execute 0 1 (.withFunction 1), .execute 0 1 .toJSONArray,
    .execute 0 1 .null] ==
  ["ok", "ok", "ok", "ok", "ok",
   "tools:" ++ ";".intercalate (["c", "e", "f", "k", "u"].map (· ++ "|||null|null|null")),
   "result:cyclic", "result:[\"self\"]", "result:undefined", "result:cyclic",
   "err:OperationError", "err:DataCloneError", "err:DataCloneError", "err:TypeError"]

-- `tool-rejects`: a callback that rejects or throws reaches the caller as a
-- `ToolExecutionError`, with or without `naturalLanguageProperties`.
#guard outcomes [.register (tool "r" .reject) none, .register (described "t" props .throwSync) none,
    .toolSource 0, .execute 0 0 (.obj 1), .execute 0 1 (.obj 1)] ==
  ["ok", "ok", "tools:r|||null|null|null;t||d|{\"type\":\"object\"}|{\"type\":\"object\"}|null",
   "err:ToolExecutionError", "err:ToolExecutionError"]

-- `array-input`: an input whose `toJSON()` returns an array is an Object, so a tool with
-- `naturalLanguageProperties` gets it.
#guard (outcomes [.register (described "e") none, .register (described "k" props .keys) none,
    .toolSource 0, .execute 0 0 .toJSONArray, .execute 0 1 .toJSONArray]).drop 3 ==
  ["result:[7]", "result:[\"0\"]"]

-- `sorted`: a `ToolSource` sorts by code unit, so upper case comes first, and exposes schemas
-- after toJSON().
#guard outcomes [.register (described "b" { props with inputSchema := .viaToJSON }) none,
    .register (tool "B") none, .toolSource 0] ==
  ["ok", "ok", "tools:B|||null|null|null;b||d|{\"type\":\"object\",\"via\":\"toJSON\"}|{\"type\":\"object\"}|null"]

-- `follows-tools`: a `ToolSource` follows its window's tools, and its `signal` empties it for
-- good. One made with a signal that was already aborted never lists anything.
#guard outcomes [.toolSource 0 [] (some 1), .register (tool "a") none, .readTools 0, .abort 1,
    .readTools 0, .toolSource 0 [] (some 1)] ==
  ["tools:", "ok", viewA, "ok", "tools:", "tools:"]

/-! ### Frames and origins

Documents are numbered as in `harnessDocs`: 0 and 1 share origin 0, 2 has origin 2, and 3 and 4
have origin 1, where 4's `<iframe>` doesn't delegate "tool-composition". -/

-- `two-sided-opt-in`, the spec's own example: a cross-origin frame exposes a tool to its
-- parent's origin, and the parent sees it only once it also asks for that origin.
#guard outcomes [.register (tool "chart") none (exposedTo [.origin 0]) 3, .toolSource 3 [] none 0,
    .toolSource 3 [.origin 1] none 0, .execute 1 0 (.obj 1)] ==
  ["ok", "tools:", "tools:chart|||null|null|null@3", "result:{\"n\":1}"]

-- `provider-opt-in`: asking for an origin is not enough; the tool must be exposed to the
-- observer's origin too. A URL with a path names its origin.
#guard outcomes [.register (tool "w") none {} 3,
    .register (tool "v") none (exposedTo [.withPath 2]) 3,
    .toolSource 3 [.origin 1] none 0, .toolSource 3 [.origin 1] none 2] ==
  ["ok", "ok", "tools:", "tools:v|||null|null|null@3"]

-- `one-window`: a `ToolSource` lists the tools of the one window it was made for. Same-origin
-- documents see each other's tools without asking; each document has its own tool map, so
-- names repeat across documents.
#guard outcomes [.register (tool "a") none {} 1, .register (tool "a") none {} 0,
    .register (tool "b") none {} 0, .toolSource 0 [] none 0, .toolSource 1 [] none 0,
    .toolSource 0 [] none 2] ==
  ["ok", "ok", "ok", "tools:a|||null|null|null;b|||null|null|null", "tools:a|||null|null|null@1",
   "tools:"]

-- `no-policy-gate`: the "tool-composition" policy gates no API. The cross-origin frame whose
-- `<iframe>` doesn't delegate it registers, lists and waits like any other.
#guard outcomes [.register (tool "a") none {} 4, .toolSource 4 [] none 4, .execute 0 0 (.obj 1),
    .waitForToolsUntil .rejected 4] ==
  ["ok", viewA, "result:{\"n\":1}", "returned"]

-- `security`: `exposedToOrigins`, `composedUnderAncestorOrigins` and `fromOrigins` entries must
-- be potentially trustworthy origins. `registerTool()` checks them after the signal, and
-- `"*"` is only allowed alone in `composedUnderAncestorOrigins`.
#guard outcomes [.register (tool "a") none (exposedTo [.origin 0, .insecure]), .abort 0,
    .register (tool "a") (some 0) (exposedTo [.invalid]),
    .register (tool "a") none (exposedTo [.star]),
    .register (tool "a") none (composedUnder [.star, .origin 1]),
    .register (tool "a") none (composedUnder [.star]),
    .toolSource 0 [.invalid], .toolSource 0 [.insecure] none 4] ==
  ["err:SecurityError", "ok", "err:AbortError", "err:SecurityError", "err:SecurityError", "ok",
   "threw:err:SecurityError", "threw:err:SecurityError"]

-- `discarded-window`: a `ToolSource` for a window whose browsing context is gone throws, before
-- `fromOrigins` is looked at.
#guard outcomes [.toolSource 5 [.invalid]] == ["threw:err:InvalidStateError"]

-- `execute-exposure`: `Tool.execute()` runs the tool on behalf of the document whose
-- `ToolSource` listed the `Tool`, and checks exposure again against that document's origin. A
-- document of an origin the tool isn't exposed to never gets a `Tool` for it.
#guard outcomes [.register (tool "chart") none (exposedTo [.origin 0]) 3,
    .toolSource 3 [.origin 1] none 0, .toolSource 3 [.origin 1] none 2, .execute 0 0 (.obj 2)] ==
  ["ok", "tools:chart|||null|null|null@3", "tools:", "result:{\"n\":2}"]

/-! ### Exposure to the browser agent

The harness can't see what the browser agent is shown, so these only check the model's reading
of "is exposed to the browser agent". -/

/-- The tools the browser agent may be shown after `ops`, as `name@document`. -/
def agentSees (ops : List Op) : List String :=
  ((run {} ops).head?.map fun p =>
    (p.1.tools.filter (exposedToBrowserAgent p.1)).map fun d => s!"{d.name}@{d.doc}").getD []

-- `agent-composition`: document 2 (origin 2) is framed by documents of origin 0. Its tool is
-- shown to the browser agent only when it names that origin, or `"*"`, in
-- `composedUnderAncestorOrigins`. Documents 0 and 1 have no cross-origin ancestor.
#guard agentSees [.register (described "plain") none {} 2,
    .register (described "named") none (composedUnder [.origin 0]) 2,
    .register (described "other") none (composedUnder [.origin 1]) 2,
    .register (described "any") none (composedUnder [.star]) 2,
    .register (described "top") none {} 0, .register (described "inner") none {} 1] ==
  ["named@2", "any@2", "top@0", "inner@1"]

-- `agent-needs`: a tool without `naturalLanguageProperties` is never shown, and neither is any
-- tool of document 4, which isn't allowed to use "tool-composition".
#guard agentSees [.register (tool "bare") none (composedUnder [.star]) 3,
    .register (described "ok") none (composedUnder [.star]) 3,
    .register (described "blocked") none (composedUnder [.star]) 4] ==
  ["ok@3"]

/-! ### Calls in flight at the same time

`Op.concurrent` starts its actions from one script without awaiting them. `allOf` is how the
harness prints their outcomes, and `anyOf` a set of outcomes the spec allows. -/

/-- The outcomes of an `Op.concurrent`'s actions, as the harness prints them. -/
def allOf (l : List String) : String := "all:" ++ jsonArray l

/-- Outcomes the spec allows for one operation, any one of which is right. -/
def anyOf (l : List String) : String := "any:" ++ jsonArray l

-- `concurrent-unregistration-execution-race`, the spec's own example with the calls in flight
-- together: `execute()` on the old `Tool`, then unregistering it and registering a new `a`
-- in the same script. The execution can't run the new tool in any order; the new `a` is
-- registered afterwards.
#guard outcomes [.register (tool "a") (some 0), .toolSource 0,
    .concurrent [.execute 0 0 (.obj 10) .none, .abort 0, .register (tool "a") none {}],
    .readTools 0] ==
  ["ok", viewA, allOf ["err:NotFoundError", "ok", "ok"], viewA]

-- `source-in-script`: a `ToolSource` made in a script gets its tools from a task, so once
-- everything has settled it lists what is registered then, whatever the script did in between.
#guard outcomes [.concurrent [.register (tool "a") (some 0) {}, .toolSource 0 [] none, .abort 0]] ==
  [allOf ["err:AbortError", "tools:", "ok"]]
#guard outcomes [.concurrent [.toolSource 0 [] none, .register (tool "a") none {}]] ==
  [allOf [viewA, "ok"]]

-- `self-unregistration`: a tool whose callback unregisters it still completes, and is gone
-- afterwards.
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .toolSource 0,
    .execute 0 0 (.obj 1), .readTools 0] ==
  ["ok", viewA, "result:{\"n\":1}", "tools:"]
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .toolSource 0,
    .concurrent [.execute 0 0 (.obj 1) .none, .toolSource 0 [] none]] ==
  ["ok", viewA, allOf ["result:{\"n\":1}", "tools:"]]

-- `execution-order`: the WebMCP parallel queue keeps two calls on one document's tools in
-- order, so the first runs and the second finds the tool gone.
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .toolSource 0,
    .concurrent [.execute 0 0 (.obj 1) .none, .execute 0 0 (.obj 2) .none]] ==
  ["ok", viewA, allOf ["result:{\"n\":1}", "err:NotFoundError"]]

-- `execution-order-across-documents`: calls on tools of two documents queue their tasks on
-- each document, and either may run first. Here both tools were registered with one signal and
-- each unregisters both, so the one that runs second is gone.
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0) {} 0,
    .register (tool "b" .unregisterSelf) (some 0) {} 1, .toolSource 0, .toolSource 1,
    .concurrent [.execute 0 0 (.obj 1) .none, .execute 1 0 (.obj 2) .none]] ==
  ["ok", "ok", viewA, "tools:b|||null|null|null@1",
   anyOf [allOf ["result:{\"n\":1}", "err:NotFoundError"],
     allOf ["err:NotFoundError", "result:{\"n\":2}"]]]

-- `register-resolve-race`: a callback that aborts a registration signal may run before or
-- after the task that resolves a registration made with it in the same script.
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .toolSource 0,
    .concurrent [.execute 0 0 (.obj 1) .none, .register (tool "b") (some 0) {}]] ==
  ["ok", viewA, anyOf [allOf ["result:{\"n\":1}", "ok"],
    allOf ["result:{\"n\":1}", "err:AbortError"]]]

-- `pending-execution-removal-race`: aborting an execution's signal rejects it at once, though
-- the callback still runs (here it unregisters its tool). A signal aborted before the call
-- rejects it before anything runs; one given to a call that already failed changes nothing.
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .toolSource 0,
    .concurrent [.execute 0 0 (.obj 1) .live, .cancel 0], .readTools 0] ==
  ["ok", viewA, allOf ["err:AbortError", "ok"], "tools:"]
#guard outcomes [.register (tool "a" .unregisterSelf) (some 0), .toolSource 0,
    .concurrent [.execute 0 0 (.obj 1) .aborted, .execute 0 0 .toJSONNumber .live, .cancel 1],
    .readTools 0] ==
  ["ok", viewA, allOf ["err:AbortError", "err:DataCloneError", "ok"], viewA]

-- `wait-for-tools`: `waitForToolsUntil()` returns, and leaves the tools a `ToolSource` lists
-- alone. With no argument, Web IDL throws a TypeError.
#guard outcomes [.register (tool "a") none, .waitForToolsUntil .pending, .toolSource 0,
    .waitForToolsUntil .rejected, .waitForToolsUntil .missing 4] ==
  ["ok", "returned", viewA, "returned", "threw:err:TypeError"]

end WebMCP.Examples
