/-!
# An executable model of the WebMCP spec

This file models one slice of the WebMCP spec, for a fixed frame tree of documents on several
origins (`harnessDocs`):

* `ToolManager.registerTool()`: Web IDL conversion failures, the validation steps in spec order,
  `naturalLanguageProperties` given or not, schema serialization, `exposedToOrigins`,
  `composedUnderAncestorOrigins`, and unregistration through the registration `signal`
* `ToolSource`: the constructor's errors, `fromOrigins`, which of a document's tools a
  `ToolSource` lists for the document that made it, sorted by name, with the members a `Tool`
  exposes, and its `signal`, which empties it
* `Tool.execute()`: the caller being the document whose `ToolSource` listed the `Tool`, the
  input serialized to JSON or structured-cloned, lookup by tool id in the `Tool`'s source
  document, the exposure check, and how the callback's outcome becomes a result or an error
* `ToolManager.waitForToolsUntil()`: Web IDL conversion and the document's pending tool
  readiness count
* which tools the browser agent may be shown ("is exposed to the browser agent"), from
  `naturalLanguageProperties`, the "tool-composition" policy and
  `composedUnderAncestorOrigins`
* calls started together without awaiting, with every outcome the spec's ordering allows

Spec: <https://webmachinelearning.github.io/webmcp/> at upstream commit recorded in
`spec/anchors.json`. Every definition names the algorithm it models with a `Spec:` line giving
the algorithm's anchor in `index.bs`; `tools/check-spec.cjs` fails when the text of one of those
algorithms changes upstream, so the model cannot silently fall behind.

## Abstractions

The model is deliberately smaller than the spec. Each simplification below is either harmless
for this slice or listed as not covered in the README:

* Realms and events are not modelled. Calls are awaited one at a time, and the page is left to
  settle after each, so every step a call enqueued on the WebMCP parallel queue and every task
  those steps queued has run before the next call. The exceptions are `Op.registerAbortSync`,
  which aborts the signal before the registration promise settles, and `Op.concurrent`, which
  starts several calls from one script before awaiting them. For those, each call's work is
  split into its synchronous method steps and its queued tasks, at the granularity where an
  order the spec leaves open can change an outcome: the order in which the queued "tool execute
  steps" of different documents run, and whether a callback's abort comes before a
  registration's resolving task (see `concurrent`). Where several orders are allowed, `step`
  returns every outcome. The execution `signal` is only given in `Op.concurrent`; the callback's
  own `signal` and the pending tool executions maps are not modelled, since no outcome the
  harness sees depends on them.
* A `ToolSource` is read after the page has settled, so its `tools` are what "update the tool
  sources of a browsing context" last gave it: a function of the source document's tool map.
  The `change` event, and that an unchanged list keeps its `Tool` objects, are not modelled.
* A callback only settles as its `Behavior` says, except that an `unregisterSelf` tool aborts its
  own registration signal first.
* Author-supplied values are drawn from small enumerations (`Schema`, `Behavior`, `Input`,
  `Annotations`) whose serializations are fixed. The harness builds the matching JavaScript
  values.
* Names are compared with `String` order. The spec orders by code units; the two agree on every
  name `validName` accepts, because those are ASCII.
* `toJSON()` on a schema, an input or a result runs no page script here, so it can't register a
  tool or detach the document. The second duplicate-name check and the second "fully active"
  check that `registerTool()` makes after serializing the schemas therefore can't fail, and are
  omitted, and so are the "fully active" checks `Tool.execute()` and "invoke the execute
  callback" make after serializing.
* Documents are abstract: a fixed list (`harnessDocs`) in tree order, each with an origin (a
  number; equal numbers are same origin, and none is opaque), its parent, and whether it is
  allowed to use "tool-composition". Every document is fully active, in the same traversable
  navigable, and never navigates or unloads, so the "fully active", traversable and
  opaque-origin checks never fail, "target document unloaded" never happens, and a `ToolSource`
  always tracks the one document it was made for. Each document's tool manager's tool map is
  the part of `State.tools` tagged with its index. A `ToolSource` can also be made for a window
  whose browsing context was discarded: a target that is not in the frame tree.
* The argument to `waitForToolsUntil()` is drawn from `ReadinessArg`. A promise that settles
  does so before the harness's next call, so its reaction releases the call's hold on the
  document's pending tool readiness count within the same operation. The implementation-defined
  timeout that also releases it is not modelled: it only changes "tools ready", which only an
  observation reads, and observations are not modelled. Issue #328 (tools ready starting false)
  is not resolved, so tools ready starts true, as the spec says today.
* `exposedToOrigins`, `composedUnderAncestorOrigins` and `fromOrigins` entries are drawn from
  `OriginArg`: an origin's serialization, a URL with a path, a string the URL parser rejects, a
  URL that isn't potentially trustworthy, and `"*"`.
* `Tool.execute()`'s caller document is the one whose `ToolSource` listed the `Tool`
  (`ToolObject.realm`), whichever document's script makes the call, so an execution doesn't
  name a document. A `Window` is never reused for another document here.
* A serialized tool value is a string either way: the JSON, or, for a tool without natural
  language properties, how the harness prints the structured clone (`Input.serialize`). No
  input in `Input` serializes in the caller and then fails to deserialize in the tool's realm,
  so "undeserializable input" never happens. A `ToolExecutionError`'s `message` and `cause`
  are fixed by the harness's callbacks and checked there.

## Spec terms and their Lean names

| Spec | Lean |
|---|---|
| `ToolManagerTool` dictionary (the first `registerTool()` argument) | `ToolManagerTool` |
| `NaturalLanguageProperties` dictionary | `NaturalLanguageProperties` |
| `exposedToOrigins` and `composedUnderAncestorOrigins` of `ToolManagerRegisterToolOptions` | `Exposure` |
| tool definition (a value in the tool map) | `ToolDef` |
| natural language properties (a struct on a tool definition) | `Properties` |
| tool id | `ToolDef.id`, `ToolObject.id` |
| `ToolSource` object | `Source` (`State.sources`) |
| `Tool` object in a `ToolSource`'s `tools` | `ToolObject` (what the caller holds), `ToolView` (what it exposes) |
| tool manager (its tool map) | `State` (`State.tools`, per document by `ToolDef.doc`) |
| document, its origin, its ancestors, allowed to use "tool-composition" | an index into `State.docs`, `docOrigin`, `ancestors`, `docAllowed` |
| tool is exposed to an origin | `toolIsExposed` |
| exposed origins, composition under ancestors | `ToolDef.exposedOrigins`, `ToolDef.composition` |
| `exposedToOrigins`, `composedUnderAncestorOrigins`, `fromOrigins` | `OriginArg`, `parseOrigins`, `parseComposition` |
| update the tool sources of a browsing context | `requested`, `discover` |
| apply tool definitions, stop observing | `Source.definitions`, `Source.observing` |
| `registerTool()` | `registerTool`; its validation steps are `registerToolChecks` |
| the abort steps `registerTool()` adds to its `signal` | `ToolDef.signal`, `State.abortSteps` |
| unregister a tool (run by those abort steps) | `unregisterBySignal` |
| `new ToolSource()`, `ToolSource.tools` | `toolSource`, `readTools`, `readSource` |
| `Tool.execute()` | `executeTool` |
| serialize a JavaScript object to a JSON object string, StructuredSerialize | `Schema.serializes`, `Input.serialize` |
| `waitForToolsUntil()`, pending tool readiness count, tools ready | `waitForToolsUntil`, `State.readiness`, `toolsReady` |
| tool execute steps | `toolExecuteSteps` |
| invoke the execute callback | `invokeExecuteCallback`, `callbackResult` |
| tool execution error, its corresponding exception name | `ToolExecutionError`, `ToolExecutionError.exceptionName` |
| `Tool.execute()`'s `completionSteps` | `completionOutcome` |
| is exposed to the browser agent | `exposedToBrowserAgent` |
| calls started from one script, then awaited | `Op.concurrent`, `Action`, `concurrent` |
| a call's synchronous steps; its queued tasks | `syncAction`, `syncPhase`; `Pending`, `asyncStep`, `asyncPhase`, `callChoices` |

`Tool` alone is not used as a Lean name: the spec's `Tool` object is split here into the
`ToolObject` a caller holds and the `ToolView` it exposes, and a bare `Tool` would read as either,
or as the `ToolManagerTool` dictionary.
-/
namespace WebMCP

/-- An exception a caller can observe: the `TypeError`s thrown by Web IDL and by JSON
    serialization, and the `DOMException` names the spec throws or rejects with. Failures of a
    tool's execution reach the caller only as one of these, through
    `ToolExecutionError.exceptionName`. -/
inductive Err where
  /-- A `TypeError`. -/
  | typeError
  /-- An `"InvalidStateError"` `DOMException`. -/
  | invalidState
  /-- An `"AbortError"` `DOMException` (an aborted signal's default reason). -/
  | abort
  /-- A `"NotFoundError"` `DOMException` ("tool not found"). -/
  | notFound
  /-- An `"OperationError"` `DOMException` ("unserializable result"). -/
  | operation
  /-- A `"SecurityError"` `DOMException`: an `exposedToOrigins`, `composedUnderAncestorOrigins`
      or `fromOrigins` entry is not a potentially trustworthy origin. -/
  | security
  /-- A `"DataCloneError"` `DOMException`: `StructuredSerialize` threw on an input. -/
  | dataClone
  /-- A `ToolExecutionError` ("tool rejected"): the tool's own callback rejected or threw. -/
  | toolExecution
  deriving Repr, DecidableEq

/-- A "tool execution error": why a tool execution failed. "target document unloaded" and
    "undeserializable input" are left out: documents never unload in the model, and no `Input`
    fails to deserialize. -/
inductive ToolExecutionError where
  /-- "tool not found": the tool is not registered in the target document. -/
  | toolNotFound
  /-- "tool rejected": the `execute` callback returned a rejected promise. -/
  | toolRejected
  /-- "unserializable result": the tool's result could not be serialized. -/
  | unserializableResult
  deriving Repr, DecidableEq

/-- A tool execution error's "corresponding exception name", row by row from the spec's table.
    Spec: [#tool-execution-error](https://webmachinelearning.github.io/webmcp/#tool-execution-error) -/
def ToolExecutionError.exceptionName : ToolExecutionError → Err
  | .toolNotFound         => .notFound
  | .toolRejected         => .toolExecution
  | .unserializableResult => .operation

/-- The exception's `name`, as the harness reports it. -/
def Err.name : Err → String
  | .typeError     => "TypeError"
  | .invalidState  => "InvalidStateError"
  | .abort         => "AbortError"
  | .notFound      => "NotFoundError"
  | .operation     => "OperationError"
  | .security      => "SecurityError"
  | .dataClone     => "DataCloneError"
  | .toolExecution => "ToolExecutionError"


/-- An origin. The model never looks inside one: two origins are same origin exactly when they
    are equal, and none is opaque. The harness maps each to a real origin (see `docs/harness.md`). -/
abbrev Origin := Nat

/-- A document in the frame tree: its origin, the document its `<iframe>` is in, and whether it
    is allowed to use the "tool-composition" feature. -/
structure Doc where
  /-- The document's origin. -/
  origin : Origin
  /-- The document whose `<iframe>` holds this one, or `none` for the top-level document. -/
  parent : Option Nat
  /-- Whether the document is allowed to use the "tool-composition" policy-controlled feature. -/
  allowed : Bool
  deriving Repr, DecidableEq

/-- The frame tree the harness serves, in tree order. The index of a document in this list is
    how operations name it.

    0. the top-level document, origin 0
    1. an `<iframe>` in 0, origin 0
    2. an `<iframe allow="tool-composition">` in 1, origin 2
    3. an `<iframe allow="tool-composition">` in 0, origin 1
    4. an `<iframe>` in 0, origin 1, so not allowed to use "tool-composition"

    The feature's default allowlist is `'self'`, so a cross-origin frame is allowed to use it only
    when its `<iframe>` delegates it. It gates no API: it only decides which tools the browser
    agent may be shown (`exposedToBrowserAgent`). Origin 3 belongs to no document.
    Spec: [#permissions-policy](https://webmachinelearning.github.io/webmcp/#permissions-policy) -/
def harnessDocs : List Doc :=
  [⟨0, none, true⟩, ⟨0, some 0, true⟩, ⟨2, some 1, true⟩, ⟨1, some 0, true⟩, ⟨1, some 0, false⟩]

/-- A string in `exposedToOrigins`, `composedUnderAncestorOrigins` or `fromOrigins`, before the
    URL parser runs. -/
inductive OriginArg where
  /-- The serialization of this origin. -/
  | origin (o : Origin)
  /-- A URL with this origin and a path and query, so it is not an origin's serialization. -/
  | withPath (o : Origin)
  /-- A string the URL parser fails on. -/
  | invalid
  /-- A URL whose origin is not potentially trustworthy (`http:` on a public host). -/
  | insecure
  /-- The string `"*"`. The URL parser fails on it; alone in `composedUnderAncestorOrigins` it
      is never parsed (`parseComposition`). -/
  | star
  deriving Repr, DecidableEq

/-- "Let parsedURL be the result of running the URL parser on origin. If parsedURL is failure
    or its origin is not potentially trustworthy, then ... a "SecurityError" DOMException": the
    origin, or `none` for that error. -/
def OriginArg.parse : OriginArg → Option Origin
  | .origin o   => some o
  | .withPath o => some o
  | .invalid    => none
  | .insecure   => none
  | .star       => none

/-- The loop `registerTool()` runs over `exposedToOrigins` and the `ToolSource` constructor over
    `fromOrigins`: the parsed origins in order, or `none` when one of them fails with a
    `SecurityError`.
    Spec: [#tool-manager-register-tool-options](https://webmachinelearning.github.io/webmcp/#tool-manager-register-tool-options)
    Spec: [#dom-toolsource-toolsource](https://webmachinelearning.github.io/webmcp/#dom-toolsource-toolsource) -/
def parseOrigins (l : List OriginArg) : Option (List Origin) :=
  l.mapM OriginArg.parse

/-- A tool definition's "composition under ancestors": "any", or a list of origins. -/
inductive Composition where
  /-- "any": ancestors of any origin. -/
  | any
  /-- Ancestors that are same origin with the tool's document, or have one of these origins. -/
  | origins (l : List Origin)
  deriving Repr, DecidableEq

/-- What `registerTool()` makes of `composedUnderAncestorOrigins`: "any" for exactly `["*"]`,
    otherwise the parsed origins, or `none` when one of them fails with a `SecurityError`.
    Spec: [#dom-toolmanager-registertool](https://webmachinelearning.github.io/webmcp/#dom-toolmanager-registertool) -/
def parseComposition (l : List OriginArg) : Option Composition :=
  -- "If options's composedUnderAncestorOrigins is « "*" », then set composition under ancestors
  -- to "any"."
  if l == [.star] then some .any
  else (parseOrigins l).map .origins

/-- The `exposedToOrigins` and `composedUnderAncestorOrigins` members of the
    `ToolManagerRegisterToolOptions` dictionary. (Its `signal` is passed on its own.)
    Spec: [#tool-manager-register-tool-options](https://webmachinelearning.github.io/webmcp/#tool-manager-register-tool-options) -/
structure Exposure where
  /-- `exposedToOrigins` -/
  exposedToOrigins : List OriginArg := []
  /-- `composedUnderAncestorOrigins` -/
  composedUnderAncestorOrigins : List OriginArg := []
  deriving Repr, DecidableEq


/-- "tool is exposed to an origin": the tool owner's own origin, and every origin in its
    exposed origins, may see it.
    Spec: [#tool-is-exposed-to-an-origin](https://webmachinelearning.github.io/webmcp/#tool-is-exposed-to-an-origin) -/
def toolIsExposed (owner : Origin) (exposed : List Origin) (accessing : Origin) : Bool :=
  -- "If tool owner origin is same origin with accessing origin, then return true."
  owner == accessing ||
  -- "For each allowed origin of exposed origins: If accessing origin is same origin with
  -- allowed origin, then return true."
  exposed.any (· == accessing)

/-- An `inputSchema` or `outputSchema` member of a `NaturalLanguageProperties` dictionary. -/
inductive Schema where
  /-- The member is omitted. It is required, so converting the dictionary throws a `TypeError`. -/
  | absent
  /-- The object `{type: "object"}`. -/
  | object
  /-- An object whose `toJSON()` returns `{type: "object", via: "toJSON"}`. -/
  | viaToJSON
  /-- An object whose `toJSON()` returns `[]`: an array is an Object. -/
  | toJSONArray
  /-- An object with a cycle: `JSON.stringify` throws a `TypeError`. -/
  | unserializable
  /-- The string `"x"`: converting it to the IDL `object` type throws a `TypeError`. -/
  | nonObject
  /-- An object whose `toJSON()` returns `5`, so the JSON is not an object. -/
  | toJSONNumber
  /-- An object whose `toJSON()` returns `null`, so the JSON is not an object. -/
  | toJSONNull
  deriving Repr, DecidableEq

/-- Whether Web IDL converts the member: it is `required`, and of the IDL `object` type.
    Spec: [#tool-manager-tool](https://webmachinelearning.github.io/webmcp/#tool-manager-tool) -/
def Schema.converts : Schema → Bool
  | .absent | .nonObject => false
  | _ => true

/-- Whether "serialize a tool schema" returns, for a schema that converts: `false` when it
    throws.
    Spec: [#serialize-a-tool-schema](https://webmachinelearning.github.io/webmcp/#serialize-a-tool-schema)
    Spec: [#serialize-a-javascript-object-to-a-json-object-string](https://webmachinelearning.github.io/webmcp/#serialize-a-javascript-object-to-a-json-object-string) -/
def Schema.serializes : Schema → Bool
  -- "Let result be the result of serializing a JavaScript value to a JSON string given value.
  -- If this threw an exception, then rethrow that exception."
  | .unserializable => false
  -- "If parsed is not an Object, then throw a TypeError."
  | .toJSONNumber | .toJSONNull => false
  | _ => true

/-- The JSON a `Tool` exposes for a schema that registered successfully: "serialize a tool
    schema" followed by "parse a JSON string to a JavaScript value".
    Spec: [#serialize-a-tool-schema](https://webmachinelearning.github.io/webmcp/#serialize-a-tool-schema) -/
def Schema.exposed : Schema → String
  | .object      => "{\"type\":\"object\"}"
  | .viaToJSON   => "{\"type\":\"object\",\"via\":\"toJSON\"}"
  | .toJSONArray => "[]"
  | _            => "null"

/-- A `ToolAnnotations` dictionary as it is passed in: each hint's string, `"unknown"` when the
    member is omitted. -/
structure Annotations where
  /-- `effectHint` -/
  effect : String := "unknown"
  /-- `outputTrustHint` -/
  outputTrust : String := "unknown"
  /-- `audienceHint` -/
  audience : String := "unknown"
  deriving Repr, DecidableEq

/-- Whether Web IDL converts the dictionary: each member is an enumeration, and a string that is
    not one of its values throws a `TypeError`.
    Spec: [#tool-manager-tool](https://webmachinelearning.github.io/webmcp/#tool-manager-tool) -/
def Annotations.converts (a : Annotations) : Bool :=
  ["unknown", "none", "modifies", "consequential"].contains a.effect &&
  ["unknown", "trusted", "untrusted"].contains a.outputTrust &&
  ["unknown", "user", "developer"].contains a.audience

/-- The `annotations` a `Tool` exposes, as JSON with members in IDL order, or null. -/
def Annotations.exposed : Option Annotations → String
  | none => "null"
  | some a =>
    "{\"effectHint\":\"" ++ a.effect ++
    "\",\"outputTrustHint\":\"" ++ a.outputTrust ++
    "\",\"audienceHint\":\"" ++ a.audience ++ "\"}"

/-- What the author's `execute` callback does when invoked. -/
inductive Behavior where
  /-- Resolves with the input object it received. -/
  | echo
  /-- Resolves with `Object.keys(input)`, which shows what copy of the input the tool got. -/
  | keys
  /-- Returns a promise rejected with `new Error("no")`. -/
  | reject
  /-- Throws `new Error("no")` synchronously; Web IDL turns that into a rejected promise. -/
  | throwSync
  /-- Resolves with `undefined`. -/
  | returnUndefined
  /-- Resolves with the string `"hi"`. -/
  | returnText
  /-- Resolves with the empty string. -/
  | returnEmpty
  /-- Resolves with `null`. -/
  | returnNull
  /-- Resolves with the number `5`. -/
  | returnNumber
  /-- Resolves with an object with a cycle, which JSON cannot serialize and a structured clone
      can. -/
  | returnCyclic
  /-- Resolves with a function, which neither JSON nor a structured clone can serialize. -/
  | returnFunction
  /-- Aborts the signal its own tool was registered with, so the tool unregisters itself while
      it runs, then resolves with the input object it received. -/
  | unregisterSelf
  deriving Repr, DecidableEq

/-- The `inputObject` a caller passes to `Tool.execute()`. -/
inductive Input where
  /-- The object `{n: <n>}`. -/
  | obj (n : Nat)
  /-- The argument is omitted, so the spec uses a new empty object. -/
  | omitted
  /-- The argument is `undefined`, which Web IDL treats as omitted. -/
  | undefined
  /-- The argument is `null`: converting it to the IDL `object` type throws a `TypeError`. -/
  | null
  /-- `{n: <n>, f: <a function>}`: JSON drops `f`, and a structured clone can't copy it. -/
  | withFunction (n : Nat)
  /-- An object whose `toJSON()` returns `5`, so the JSON is not an object. -/
  | toJSONNumber
  /-- An object whose `toJSON()` returns `null`, so the JSON is not an object. -/
  | toJSONNull
  /-- An object whose `toJSON()` returns `[7]`: an array is an Object. -/
  | toJSONArray
  /-- An object `o` with `o.self = o`: JSON cannot serialize the cycle, and a structured clone
      keeps it. -/
  | cyclic
  deriving Repr, DecidableEq

/-- Whether Web IDL converts the argument to the optional IDL `object` type. -/
def Input.converts : Input → Bool
  | .null => false
  | _     => true

/-- The serialized tool value `Tool.execute()` makes of the input, or `none` when serializing
    throws. For a tool with natural language properties (`nlp`) it is the JSON of "serialize a
    JavaScript object to a JSON object string". For a tool without, it is
    `StructuredSerialize`'s record, written here as the harness prints the clone: its JSON, or
    `cyclic` for the object with a cycle. The `toJSON()` inputs carry a function, so they don't
    clone.
    Spec: [#dom-tool-execute](https://webmachinelearning.github.io/webmcp/#dom-tool-execute)
    Spec: [#serialize-a-javascript-object-to-a-json-object-string](https://webmachinelearning.github.io/webmcp/#serialize-a-javascript-object-to-a-json-object-string) -/
def Input.serialize (nlp : Bool) : Input → Option String
  | .obj n          => some ("{\"n\":" ++ toString n ++ "}")
  -- "If inputObject was not given, then set inputObject to OrdinaryObjectCreate(%Object.prototype%)."
  | .omitted        => some "{}"
  | .undefined      => some "{}"
  | .withFunction n => if nlp then some ("{\"n\":" ++ toString n ++ "}") else none
  | .toJSONArray    => if nlp then some "[7]" else none
  -- "If parsed is not an Object, then throw a TypeError."
  | .toJSONNumber   => none
  | .toJSONNull     => none
  -- JSON: "If this threw an exception, then rethrow that exception."
  | .cyclic         => if nlp then none else some "cyclic"
  | .null           => none

/-- The exception `Tool.execute()` rejects with when serializing the input throws: JSON
    serialization's `TypeError`, or `StructuredSerialize`'s `"DataCloneError"`. -/
def serializeError (nlp : Bool) : Err :=
  if nlp then .typeError else .dataClone

/-- `Object.keys` of the object the tool receives, as JSON. -/
def Input.keysJSON : Input → String
  | .omitted     => "[]"
  | .undefined   => "[]"
  | .toJSONArray => "[\"0\"]"
  | .cyclic      => "[\"self\"]"
  | _            => "[\"n\"]"


/-- A `naturalLanguageProperties` member, as JavaScript values before Web IDL conversion.
    Spec: [#tool-manager-tool](https://webmachinelearning.github.io/webmcp/#tool-manager-tool) -/
structure NaturalLanguageProperties where
  /-- `title`, or `none` when omitted. -/
  title : Option String
  /-- `description`, or `none` when the required member is missing. -/
  description : Option String
  /-- `inputSchema` -/
  inputSchema : Schema
  /-- `outputSchema` -/
  outputSchema : Schema
  /-- `annotations`, or `none` when omitted. -/
  annotations : Option Annotations
  deriving Repr

/-- The arguments to `registerTool()`, as JavaScript values before Web IDL conversion.
    Spec: [#tool-manager-tool](https://webmachinelearning.github.io/webmcp/#tool-manager-tool) -/
structure ToolManagerTool where
  /-- `name` -/
  name : String
  /-- `naturalLanguageProperties`, or `none` when omitted. -/
  naturalLanguageProperties : Option NaturalLanguageProperties
  /-- What `execute` does. -/
  behavior : Behavior
  deriving Repr

/-- The spec's "natural language properties" struct.
    Spec: [#natural-language-properties](https://webmachinelearning.github.io/webmcp/#natural-language-properties) -/
structure Properties where
  /-- "title": null when the member was omitted. -/
  title : Option String
  /-- "description" -/
  description : String
  /-- "input schema" -/
  inputSchema : Schema
  /-- "output schema" -/
  outputSchema : Schema
  /-- "annotations" -/
  annotations : Option Annotations
  deriving Repr, DecidableEq

/-- The spec's "tool definition" struct, trimmed to what this slice observes.
    Spec: [#tool-definition](https://webmachinelearning.github.io/webmcp/#tool-definition) -/
structure ToolDef where
  /-- "tool id": a unique internal value. -/
  id : Nat
  /-- "name" -/
  name : String
  /-- "natural language properties": null when the tool was registered without
      `naturalLanguageProperties`. -/
  properties : Option Properties
  /-- What the tool's callback does ("execute steps"). -/
  behavior : Behavior
  /-- The registration signal whose abort steps unregister this tool. The spec keeps this on
      the signal's abort steps instead; the model only needs to know which signal it was. -/
  signal : Option Nat
  /-- The document whose tool manager's tool map holds this definition (the tool owner). The
      spec keeps one tool map per document; the model keeps them all in `State.tools`, tagged
      with this. -/
  doc : Nat
  /-- "exposed origins" -/
  exposedOrigins : List Origin
  /-- "composition under ancestors" -/
  composition : Composition
  deriving Repr, DecidableEq

/-- A `Tool` object in a `ToolSource`'s `tools`: the "tool id" it identifies, its name, the
    document it came from and that document's origin, the document it was created for, and
    whether its tool has natural language properties. -/
structure ToolObject where
  /-- `Tool`'s "tool id" -/
  id : Nat
  /-- `Tool`'s "name" -/
  name : String
  /-- `Tool`'s "source": the window of this document. -/
  source : Nat
  /-- `Tool`'s "origin" -/
  origin : Origin
  /-- The document whose `ToolSource` listed this `Tool`, in its realm: "this's relevant global
      object's associated Document", which `Tool.execute()` takes as the caller document. -/
  realm : Nat
  /-- `Tool`'s "has natural language properties" -/
  nlp : Bool
  deriving Repr, DecidableEq


/-- The members of a `Tool` the harness compares, rendered as strings.
    Spec: [#tool-interface](https://webmachinelearning.github.io/webmcp/#tool-interface) -/
structure ToolView where
  /-- `name` -/
  name : String
  /-- `title` -/
  title : String
  /-- `description` -/
  description : String
  /-- `inputSchema`, as JSON -/
  inputSchema : String
  /-- `outputSchema`, as JSON -/
  outputSchema : String
  /-- `annotations`, as JSON -/
  annotations : String
  /-- `source`, as the index of its document, or `none` when it is the caller's own window. The
      harness checks that `origin` is that document's origin. -/
  source : Option Nat
  deriving Repr, DecidableEq

/-- A `ToolSource` object: the document that constructed it, the document whose browsing context
    it tracks, its "from origins", and the `signal` it was given. -/
structure Source where
  /-- The document the `ToolSource` was constructed in (the "observer document"). -/
  observer : Nat
  /-- The document of the `ToolSource`'s "source browsing context". -/
  target : Nat
  /-- "from origins" -/
  fromOrigins : List Origin
  /-- The `signal` option: aborting it makes the `ToolSource` stop observing. -/
  signal : Option Nat
  deriving Repr, DecidableEq

/-- Every document's tool manager, plus the callers' own state. -/
structure State where
  /-- The frame tree, in tree order. No operation changes it. -/
  docs : List Doc := harnessDocs
  /-- Source of fresh "unique internal values" for tool ids. -/
  nextId : Nat := 0
  /-- Every document's "tool map", in insertion order. A definition's `doc` says whose. -/
  tools : List ToolDef := []
  /-- The `AbortSignal`s that have fired. -/
  aborted : List Nat := []
  /-- The `ToolSource`s constructed so far, in order; `none` for a constructor call that threw. -/
  sources : List (Option Source) := []
  /-- The `Tool` objects each read of a `ToolSource`'s `tools` returned, in order (none for a
      constructor call that threw). -/
  toolObjects : List (List ToolObject) := []
  /-- The "unregister a tool" abort steps `registerTool()` added, as (signal, tool id) pairs in
      the order they were added. The model never reads this: unregistering goes by
      `ToolDef.signal`. It is kept so that `Proofs.lean` can state the spec's `Assert` in
      "unregister a tool" about the steps the spec actually runs. -/
  abortSteps : List (Nat × Nat) := []
  /-- Every tool manager's "pending tool readiness count", as one entry per call that is still
      counted (its promise hasn't settled), holding the document whose tool manager it is in.
      Document `doc`'s count is the number of entries equal to `doc`. -/
  readiness : List Nat := []
  deriving Repr, DecidableEq


/-- What `waitForToolsUntil()` is passed. Web IDL converts every value to a `Promise<any>`;
    only a missing argument fails conversion. -/
inductive ReadinessArg where
  /-- No argument. -/
  | missing
  /-- A promise that is already fulfilled. -/
  | fulfilled
  /-- A promise that is already rejected, which nothing else handles. -/
  | rejected
  /-- A promise that never settles. -/
  | pending
  /-- A value that is not a promise, so it converts to a fulfilled promise. -/
  | value
  deriving Repr, DecidableEq

/-- The `signal` option of a `Tool.execute()` started in an `Op.concurrent`. -/
inductive ExecSignal where
  /-- No `signal`. -/
  | none
  /-- A signal that a later `Action.cancel` may abort. -/
  | live
  /-- A signal that was aborted before the call. -/
  | aborted
  deriving Repr, DecidableEq

/-- One call started in an `Op.concurrent`, without awaiting it. -/
inductive Action where
  /-- `registerTool(t, {signal, exposedToOrigins, composedUnderAncestorOrigins})`. -/
  | register (t : ToolManagerTool) (signal : Option Nat) (exp : Exposure)
  /-- Abort a signal. -/
  | abort (signal : Nat)
  /-- `new ToolSource(w, {fromOrigins, signal})` for document `target`'s window `w`; its `tools`
      are read once every call of the operation has settled. -/
  | toolSource (target : Nat) (fromOrigins : List OriginArg) (signal : Option Nat)
  /-- `tool.execute(input, {signal})` with the `index`-th `Tool` of the `call`-th read before
      this operation. -/
  | execute (call index : Nat) (input : Input) (signal : ExecSignal)
  /-- Abort the execution signal of the `target`-th action, if it is an `execute` with a `live`
      signal that has started. -/
  | cancel (target : Nat)
  deriving Repr

/-- One call the harness makes, in document `doc` (0, the top-level document, when not given). -/
inductive Op where
  /-- `await registerTool(t, {signal, exposedToOrigins, composedUnderAncestorOrigins})`. -/
  | register (t : ToolManagerTool) (signal : Option Nat) (exp : Exposure := {})
      (doc : Nat := 0)
  /-- `registerTool(t, {signal, ...})`, then abort that signal before awaiting the promise. -/
  | registerAbortSync (t : ToolManagerTool) (signal : Nat) (exp : Exposure := {})
      (doc : Nat := 0)
  /-- Abort a signal: one a tool was registered with, a `ToolSource` was given, or both. -/
  | abort (signal : Nat)
  /-- `new ToolSource(w, {fromOrigins, signal})` for document `target`'s window `w`, then read
      its `tools` once the page has settled. A `target` outside the frame tree is a window whose
      browsing context was discarded. -/
  | toolSource (target : Nat) (fromOrigins : List OriginArg := []) (signal : Option Nat := none)
      (doc : Nat := 0)
  /-- Read the `tools` of the `source`-th `ToolSource` again. -/
  | readTools (source : Nat)
  /-- `await tool.execute(input)` with the `index`-th `Tool` of the `call`-th read. The caller
      document is the one whose `ToolSource` listed it, whichever document's script this runs
      in. -/
  | execute (call index : Nat) (input : Input)
  /-- Start each action in turn from one script in document `doc`, without awaiting any, then
      await them all. -/
  | concurrent (actions : List Action) (doc : Nat := 0)
  /-- `waitForToolsUntil(arg)`: the method returns or throws synchronously. -/
  | waitForToolsUntil (arg : ReadinessArg) (doc : Nat := 0)
  deriving Repr

/-- What a call settles with. -/
inductive Outcome where
  /-- Fulfilled with undefined. -/
  | ok
  /-- Rejected with this exception. -/
  | err (e : Err)
  /-- A `ToolSource`'s `tools`. -/
  | tools (ts : List ToolView)
  /-- `Tool.execute()` fulfilled with this value, as the harness prints it. -/
  | result (value : String)
  /-- The trace refers to a `Tool` or a `ToolSource` no earlier operation made. The harness
      never sends such a trace, and treats this outcome as its own bug. -/
  | invalidRequest
  /-- The outcomes of the calls of an `Op.concurrent`, one per action, in order. -/
  | all (os : List Outcome)
  /-- A method that returns `undefined` returned. -/
  | returned
  /-- A method or a constructor threw this exception synchronously. -/
  | threw (e : Err)
  deriving Repr, BEq


/-- One `Tool` as the harness prints it: its members separated by `|`, then `@<document>` when
    its `source` is not the caller's own window. -/
def ToolView.render (v : ToolView) : String :=
  "|".intercalate [v.name, v.title, v.description, v.inputSchema, v.outputSchema, v.annotations] ++
  match v.source with
  | some d => "@" ++ toString d
  | none   => ""

/-- A string as a JSON string literal. -/
def jsonString (str : String) : String :=
  "\"" ++ String.join (str.toList.map fun c =>
    if c == '"' then "\\\"" else if c == '\\' then "\\\\"
    else if c == '\n' then "\\n" else if c == '\t' then "\\t"
    else if c.toNat < 32 then "\\u00" ++ (if c.toNat < 16 then "0" else "1") ++
      String.singleton (Nat.digitChar (c.toNat % 16))
    else String.singleton c) ++ "\""

/-- A list of strings as a JSON array. -/
def jsonArray (l : List String) : String :=
  "[" ++ ",".intercalate (l.map jsonString) ++ "]"

/-- An outcome as the harness prints it. The outcomes of an `Op.concurrent` are printed as
    `all:` and a JSON array of each action's outcome. -/
def Outcome.render : Outcome → String
  | .ok             => "ok"
  | .err e          => "err:" ++ e.name
  | .tools ts       => "tools:" ++ ";".intercalate (ts.map ToolView.render)
  | .result j       => "result:" ++ j
  | .invalidRequest => "invalid-request"
  | .all os         => "all:" ++ jsonArray (os.attach.map fun ⟨o, _⟩ => o.render)
  | .returned       => "returned"
  | .threw e        => "threw:err:" ++ e.name


/-- The outcomes the spec allows for one call, as the harness compares them: the outcome itself
    when there is one, or `any:` and a JSON array of every allowed outcome. -/
def renderSet : List Outcome → String
  | [o] => o.render
  | os  => "any:" ++ jsonArray (os.map Outcome.render)

/-- A code point allowed in a tool name: ASCII alphanumeric, `_`, `-` or `.`. -/
def validNameChar (c : Char) : Bool :=
  c.isAlphanum || c == '_' || c == '-' || c == '.'

/-- The name rule from the "tool definition" struct and `registerTool()`: length 1 to 128 and
    only `validNameChar`s. `String.length` counts code points and the spec counts code units;
    they agree whenever every character passes `validNameChar`, and any other name is rejected
    either way. -/
def validName (n : String) : Bool :=
  0 < n.length && n.length ≤ 128 && n.all validNameChar

/-- Whether document `doc` is allowed to use the "tool-composition" feature. A document the
    frame tree doesn't have is not. -/
def docAllowed (s : State) (doc : Nat) : Bool :=
  (s.docs[doc]?.map (·.allowed)).getD false


/-- Document `doc`'s origin. -/
def docOrigin (s : State) (doc : Nat) : Origin :=
  (s.docs[doc]?.map (·.origin)).getD 0

/-- Whether document `doc`'s tool manager's tool map has a tool named `n`. -/
def hasName (s : State) (doc : Nat) (n : String) : Bool :=
  s.tools.any (fun d => d.doc == doc && d.name == n)

/-- The tool ids in the tool map. -/
def ids (s : State) : List Nat := s.tools.map (·.id)

/-- Whether converting a `NaturalLanguageProperties` dictionary succeeds: `description`,
    `inputSchema` and `outputSchema` are required, the schemas are IDL `object`s, and the
    members of `annotations` are enumerations.
    Spec: [#tool-manager-tool](https://webmachinelearning.github.io/webmcp/#tool-manager-tool) -/
def NaturalLanguageProperties.converts (p : NaturalLanguageProperties) : Bool :=
  p.description.isSome && p.inputSchema.converts && p.outputSchema.converts &&
  (p.annotations.map (·.converts)).getD true


/-- Whether converting the arguments to a `ToolManagerTool` dictionary succeeds. Web IDL
    converts the dictionary before the method steps run, so any failure here is a `TypeError`
    that comes before every spec step. `naturalLanguageProperties` is optional.
    Spec: [#tool-manager-tool](https://webmachinelearning.github.io/webmcp/#tool-manager-tool) -/
def converts (t : ToolManagerTool) : Bool :=
  (t.naturalLanguageProperties.map (·.converts)).getD true

/-- The steps `registerTool()` runs when `naturalLanguageProperties` exists, in spec order.
    `none` means every one passes.
    Spec: [#dom-toolmanager-registertool](https://webmachinelearning.github.io/webmcp/#dom-toolmanager-registertool) -/
def propertiesChecks (p : NaturalLanguageProperties) : Option Err :=
  -- "If nlp's description is the empty string, then return a promise rejected with an
  -- "InvalidStateError" DOMException."
  if p.description == some "" then some .invalidState
  -- "Let stringified input schema be the result of serializing a tool schema given nlp's
  -- inputSchema. If serializing a tool schema threw an exception, then return a promise rejected
  -- with that exception." Then the same for the output schema.
  else if !p.inputSchema.serializes then some .typeError
  else if !p.outputSchema.serializes then some .typeError
  else none

/-- The checks of `registerTool()` in document `doc`, in spec order. `none` means the tool is
    registered.
    Spec: [#dom-toolmanager-registertool](https://webmachinelearning.github.io/webmcp/#dom-toolmanager-registertool) -/
def registerToolChecks (s : State) (t : ToolManagerTool) (sig : Option Nat)
    (exp : Exposure) (doc : Nat) : Option Err :=
  -- Web IDL dictionary conversion.
  if !converts t then some .typeError
  -- "If tool map's values contains a tool definition whose name is tool name ..."
  else if hasName s doc t.name then some .invalidState
  -- "If either tool name is the empty string, or its length is greater than 128, or ..."
  else if !validName t.name then some .invalidState
  -- "If tool's naturalLanguageProperties exists, then: ..."
  else if let some e := t.naturalLanguageProperties.bind propertiesChecks then some e
  -- "If options's signal exists and is aborted, reject with its abort reason."
  -- (`sig` is given and has already been aborted.)
  else if (sig.map s.aborted.contains).getD false then some .abort
  -- "For each origin of options's exposedToOrigins: ... If parsedURL is failure or its origin is
  -- not potentially trustworthy, then return a promise rejected with a "SecurityError"
  -- DOMException."
  else if (parseOrigins exp.exposedToOrigins).isNone then some .security
  -- The same for composedUnderAncestorOrigins, unless it is « "*" ».
  else if (parseComposition exp.composedUnderAncestorOrigins).isNone then some .security
  else none


/-- "Set natural language properties to a new natural language properties": the struct
    `registerTool()` stores for a `naturalLanguageProperties` that passed every check.
    Spec: [#dom-toolmanager-registertool](https://webmachinelearning.github.io/webmcp/#dom-toolmanager-registertool) -/
def NaturalLanguageProperties.stored (p : NaturalLanguageProperties) : Properties :=
  { title := p.title, description := p.description.getD "", inputSchema := p.inputSchema,
    outputSchema := p.outputSchema, annotations := p.annotations }

/-- The tool definition `registerTool()` adds to document `doc` when every check passes. Its
    natural language properties are null when `naturalLanguageProperties` was not given.
    Spec: [#dom-toolmanager-registertool](https://webmachinelearning.github.io/webmcp/#dom-toolmanager-registertool) -/
def newTool (s : State) (t : ToolManagerTool) (sig : Option Nat) (exp : Exposure)
    (doc : Nat) : ToolDef :=
  { id := s.nextId, name := t.name,
    properties := t.naturalLanguageProperties.map (·.stored),
    behavior := t.behavior, signal := sig, doc,
    exposedOrigins := (parseOrigins exp.exposedToOrigins).getD [],
    composition := (parseComposition exp.composedUnderAncestorOrigins).getD (.origins []) }

/-- Add the new tool definition to document `doc`'s tool map under a fresh tool id, and, when a
    signal was given, the abort steps that unregister it. -/
def addTool (s : State) (t : ToolManagerTool) (sig : Option Nat) (exp : Exposure)
    (doc : Nat) : State :=
  { s with nextId := s.nextId + 1, tools := s.tools ++ [newTool s t sig exp doc],
           abortSteps := match sig with
             | some g => s.abortSteps ++ [(g, s.nextId)]
             | none   => s.abortSteps }

/-- `registerTool()` on document `doc`'s tool manager, awaited. The document is fully active.
    Spec: [#dom-toolmanager-registertool](https://webmachinelearning.github.io/webmcp/#dom-toolmanager-registertool) -/
def registerTool (s : State) (t : ToolManagerTool) (sig : Option Nat)
    (exp : Exposure := {}) (doc : Nat := 0) : State × Outcome :=
  match registerToolChecks s t sig exp doc with
  | some e => (s, .err e)
  | none   => (addTool s t sig exp doc, .ok)

/-- Aborting a signal runs its abort steps: "unregister a tool" for each tool it registered. A
    signal aborts at most once. A `ToolSource` given the signal stops observing
    (`Source.observing`).
    Spec: [#tool-manager-unregister-a-tool](https://webmachinelearning.github.io/webmcp/#tool-manager-unregister-a-tool) -/
def unregisterBySignal (s : State) (sig : Nat) : State × Outcome :=
  if s.aborted.contains sig then (s, .ok)
  else ({ s with aborted := sig :: s.aborted,
                 tools := s.tools.filter (·.signal != some sig) }, .ok)

/-- `registerTool()` followed by aborting its signal before the promise settles. If the tool
    was registered, the abort steps unregister it and reject the promise with the abort reason
    before the queued task can resolve it.
    Spec: [#dom-toolmanager-registertool](https://webmachinelearning.github.io/webmcp/#dom-toolmanager-registertool) -/
def registerAbortSync (s : State) (t : ToolManagerTool) (sig : Nat)
    (exp : Exposure := {}) (doc : Nat := 0) : State × Outcome :=
  let (s', o) := registerTool s t (some sig) exp doc
  let (s'', _) := unregisterBySignal s' sig
  (s'', if o == .ok then .err .abort else o)

/-- A document's "tools ready": true exactly when its tool manager's pending tool readiness
    count is 0 ("update the tools ready state").
    Spec: [#update-the-tools-ready-state](https://webmachinelearning.github.io/webmcp/#update-the-tools-ready-state) -/
def toolsReady (s : State) (doc : Nat) : Bool :=
  !s.readiness.contains doc

/-- `waitForToolsUntil(arg)` in document `doc`, after the promise's reaction has run if it
    settles. Web IDL converts every value to a promise, and the method's reaction marks a
    rejected one as handled.
    Spec: [#dom-toolmanager-waitfortoolsuntil](https://webmachinelearning.github.io/webmcp/#dom-toolmanager-waitfortoolsuntil) -/
def waitForToolsUntil (s : State) (arg : ReadinessArg) (doc : Nat := 0) : State × Outcome :=
  -- Web IDL: a missing required argument throws a TypeError before the method steps run.
  if arg == .missing then (s, .threw .typeError)
  -- "If document is not fully active, then throw an "InvalidStateError" DOMException." (Every
  -- document is fully active.)
  -- "Increment context's pending tool readiness count by 1." "React to promise: If promise was
  -- fulfilled or rejected, then run releaseSteps", which decrements it again, once.
  else if arg == .pending then ({ s with readiness := s.readiness ++ [doc] }, .returned)
  else (s, .returned)

/-- The `Tool` a `ToolSource` of document `caller` shows for a tool definition.
    Spec: [#apply-tool-definitions](https://webmachinelearning.github.io/webmcp/#apply-tool-definitions) -/
def ToolDef.view (caller : Nat) (d : ToolDef) : ToolView :=
  { name := d.name,
    -- "the empty string if properties is null, or if properties's title is null; otherwise
    -- properties's title"
    title := (d.properties.bind (·.title)).getD "",
    -- "the empty string if properties is null; otherwise properties's description"
    description := (d.properties.map (·.description)).getD "",
    -- "null if properties is null; otherwise the result of parse a JSON string to a JavaScript
    -- value ... given properties's input schema", and the same for the output schema.
    inputSchema := (d.properties.map (·.inputSchema.exposed)).getD "null",
    outputSchema := (d.properties.map (·.outputSchema.exposed)).getD "null",
    -- "null if properties is null, or if properties's annotations is null"
    annotations := Annotations.exposed (d.properties.bind (·.annotations)),
    source := if d.doc == caller then none else some d.doc }

/-- The `Tool` object "apply tool definitions" creates for a tool definition in a `ToolSource`
    of document `caller`: its tool id and name, its owner document as `source` and that
    document's origin as `origin`, in `caller`'s realm, and whether it has natural language
    properties.
    Spec: [#apply-tool-definitions](https://webmachinelearning.github.io/webmcp/#apply-tool-definitions) -/
def ToolDef.object (s : State) (caller : Nat) (d : ToolDef) : ToolObject :=
  ⟨d.id, d.name, d.doc, docOrigin s d.doc, caller, d.properties.isSome⟩

/-- Sort by name. Names are ASCII (`validName`), so `String` order is the spec's
    "code unit less than". -/
def sortTools (l : List ToolDef) : List ToolDef :=
  l.mergeSort (fun a b => decide (a.name ≤ b.name))

/-- Whether a `ToolSource` of document `observer` with these "from origins" lists any tools of
    document `target`: "If ownerOrigin is same origin with observerOrigin, or with an origin in
    registration's from origins".
    Spec: [#update-the-tool-sources-of-a-browsing-context](https://webmachinelearning.github.io/webmcp/#update-the-tool-sources-of-a-browsing-context) -/
def requested (s : State) (observer : Nat) (fromOrigins : List Origin) (target : Nat) : Bool :=
  docOrigin s target == docOrigin s observer || fromOrigins.contains (docOrigin s target)

/-- The tool definitions "update the tool sources of a browsing context" gives a `ToolSource` of
    document `observer` for document `target`: when `target` is requested, each of its tool
    definitions that is exposed to the observer's origin, in tool map order.
    Spec: [#update-the-tool-sources-of-a-browsing-context](https://webmachinelearning.github.io/webmcp/#update-the-tool-sources-of-a-browsing-context) -/
def discover (s : State) (observer : Nat) (fromOrigins : List Origin) (target : Nat) :
    List ToolDef :=
  if requested s observer fromOrigins target then
    s.tools.filter fun d => d.doc == target &&
      -- "If tool is exposed to an origin given ownerOrigin, definition's exposed origins, and
      -- observerOrigin returns true, then append definition to definitions."
      toolIsExposed (docOrigin s target) d.exposedOrigins (docOrigin s observer)
  else []

/-- A `ToolSource`'s "observing": false, for good, once its `signal` has aborted ("stop
    observing"), and from the start if it was already aborted.
    Spec: [#stop-observing](https://webmachinelearning.github.io/webmcp/#stop-observing) -/
def Source.observing (s : State) (src : Source) : Bool :=
  !(src.signal.map s.aborted.contains).getD false

/-- The tool definitions behind a `ToolSource`'s `tools` once the page has settled: what
    `discover` finds, sorted by name ("apply tool definitions"), or none when it is not
    observing. The sort is stable, and names are unique within a document.
    Spec: [#apply-tool-definitions](https://webmachinelearning.github.io/webmcp/#apply-tool-definitions) -/
def Source.definitions (s : State) (src : Source) : List ToolDef :=
  if src.observing s then sortTools (discover s src.observer src.fromOrigins src.target) else []

/-- Read a `ToolSource`'s `tools` once the page has settled. The `Tool` objects are kept in
    `State.toolObjects`, numbered by read.
    Spec: [#dom-toolsource-tools](https://webmachinelearning.github.io/webmcp/#dom-toolsource-tools) -/
def readSource (s : State) (src : Source) : State × Outcome :=
  let found := src.definitions s
  ({ s with toolObjects := s.toolObjects ++ [found.map (ToolDef.object s src.observer)] },
   .tools (found.map (ToolDef.view src.observer)))

/-- What the `ToolSource` constructor throws in document `doc`, in spec order, or the
    `ToolSource` it makes.
    Spec: [#dom-toolsource-toolsource](https://webmachinelearning.github.io/webmcp/#dom-toolsource-toolsource) -/
def newSource (s : State) (target : Nat) (fromOrigins : List OriginArg) (sig : Option Nat)
    (doc : Nat) : Except Err Source :=
  -- "If browsingContext is null, then throw an "InvalidStateError" DOMException."
  if s.docs.length ≤ target then .error .invalidState
  -- "If parsedURL is failure or its origin is not potentially trustworthy, then throw a
  -- "SecurityError" DOMException."
  else match parseOrigins fromOrigins with
  | none    => .error .security
  | some fo => .ok ⟨doc, target, fo, sig⟩

/-- `new ToolSource(w, {fromOrigins, signal})` in document `doc`, for document `target`'s window,
    then its `tools` once the page has settled. A constructor call that throws still takes a
    place in `State.sources` and in `State.toolObjects`, which are numbered by call.
    Spec: [#dom-toolsource-toolsource](https://webmachinelearning.github.io/webmcp/#dom-toolsource-toolsource) -/
def toolSource (s : State) (target : Nat) (fromOrigins : List OriginArg := [])
    (sig : Option Nat := none) (doc : Nat := 0) : State × Outcome :=
  match newSource s target fromOrigins sig doc with
  | .error e =>
    ({ s with sources := s.sources ++ [none], toolObjects := s.toolObjects ++ [[]] }, .threw e)
  | .ok src => readSource { s with sources := s.sources ++ [some src] } src

/-- Read the `tools` of the `k`-th `ToolSource` again.
    Spec: [#dom-toolsource-tools](https://webmachinelearning.github.io/webmcp/#dom-toolsource-tools) -/
def readTools (s : State) (k : Nat) : State × Outcome :=
  match s.sources[k]? with
  | some (some src) => readSource s src
  | _ => (s, .invalidRequest)

/-- How the author's callback settles, after its result is serialized: for a tool with natural
    language properties (`nlp`) by "serializing a JavaScript value to a JSON string", with
    `undefined` turned into null first, and for a tool without by `StructuredSerialize`. The
    result is the value as the harness prints it, "unserializable result" when serializing
    throws, or "tool rejected".
    Spec: [#invoke-the-execute-callback](https://webmachinelearning.github.io/webmcp/#invoke-the-execute-callback) -/
def callbackResult (b : Behavior) (nlp : Bool) (input : Input) (value : String) :
    Except ToolExecutionError String :=
  match b with
  -- "If toolPromise was fulfilled with value v": serialize v.
  | .echo            => .ok value
  | .unregisterSelf  => .ok value
  | .keys            => .ok input.keysJSON
  | .returnText      => .ok "\"hi\""
  | .returnEmpty     => .ok "\"\""
  | .returnNull      => .ok "null"
  | .returnNumber    => .ok "5"
  -- "If v is undefined, then set v to null." A structured clone keeps undefined.
  | .returnUndefined => .ok (if nlp then "null" else "undefined")
  -- "If this throws an exception, then set serializationError to unserializable result."
  | .returnCyclic    => if nlp then .error .unserializableResult else .ok "cyclic"
  | .returnFunction  => .error .unserializableResult
  -- "If toolPromise was rejected with reason r": "tool rejected"
  | .reject          => .error .toolRejected
  | .throwSync       => .error .toolRejected

/-- Run a tool definition's execute steps ("invoke the execute callback"): deserialize the
    input, then run the author's callback.
    Spec: [#invoke-the-execute-callback](https://webmachinelearning.github.io/webmcp/#invoke-the-execute-callback) -/
def invokeExecuteCallback (d : ToolDef) (input : Input) (value : String) :
    Except ToolExecutionError String :=
  -- "Assert: input is a string if and only if tool's naturalLanguageProperties exists."
  -- (`value` came from `Input.serialize` with the `Tool`'s "has natural language properties".)
  callbackResult d.behavior d.properties.isSome input value


/-- The registration signal the author's callback aborts while it runs, if any: an
    `unregisterSelf` tool's own. -/
def callbackAborts (d : ToolDef) : Option Nat :=
  if d.behavior == .unregisterSelf then d.signal else none

/-- What running the author's callback does to the page: an `unregisterSelf` tool aborts its
    registration signal, which unregisters it (and every other tool registered with that signal).
    The execution itself goes on: "Unregistering a tool does not cancel an execution that has
    already reached the invoke the execute callback steps, even when the ToolExecuteCallback
    itself performs the unregistration."
    Spec: [#tool-manager-unregister-a-tool](https://webmachinelearning.github.io/webmcp/#tool-manager-unregister-a-tool) -/
def callbackEffect (s : State) (d : ToolDef) : State :=
  match callbackAborts d with
  | some g => (unregisterBySignal s g).1
  | none   => s

/-- Look a tool id up in document `doc`'s tool manager's tool map. -/
def lookup (s : State) (doc toolId : Nat) : Option ToolDef :=
  s.tools.find? fun d => d.doc == doc && d.id == toolId

/-- "tool execute steps" in document `targetDoc`: look the tool up by its tool id, then run its
    execute steps.
    Spec: [#tool-execute-steps](https://webmachinelearning.github.io/webmcp/#tool-execute-steps) -/
def toolExecuteSteps (s : State) (targetDoc toolId : Nat) (input : Input) (json : String) :
    Except ToolExecutionError String :=
  -- "If toolMap[toolId] does not exist, then run completionSteps given null and tool not found"
  match lookup s targetDoc toolId with
  | none   => .error .toolNotFound
  | some d => invokeExecuteCallback d input json

/-- `Tool.execute()`'s `completionSteps`: resolve with the result, or reject with a
    `ToolExecutionError` for "tool rejected" and otherwise a `DOMException` whose name is the
    error's "corresponding exception name".
    Spec: [#dom-tool-execute](https://webmachinelearning.github.io/webmcp/#dom-tool-execute) -/
def completionOutcome : Except ToolExecutionError String → Outcome
  | .ok r    => .result r
  | .error e => .err e.exceptionName

/-- The page after "tool execute steps" ran: the callback's effect, if the tool was found.
    Spec: [#tool-execute-steps](https://webmachinelearning.github.io/webmcp/#tool-execute-steps) -/
def toolExecuteEffect (s : State) (targetDoc toolId : Nat) : State :=
  match lookup s targetDoc toolId with
  | none   => s
  | some d => callbackEffect s d

/-- `Tool.execute()`, awaited, with no `signal`. The caller document is the one the `Tool` was
    created for and the target document is the `Tool`'s `source`; every document is in the
    caller's traversable navigable and fully active, and no origin is opaque, so the checks for
    those never fail. Awaited on its own, nothing runs between its lookup on the WebMCP parallel
    queue and the queued "tool execute steps", so both see the same tool map. `concurrent`
    models what can happen in between.
    Spec: [#dom-tool-execute](https://webmachinelearning.github.io/webmcp/#dom-tool-execute) -/
def executeTool (s : State) (call index : Nat) (input : Input) : State × Outcome :=
  match (s.toolObjects[call]?).bind (·[index]?) with
  | none => (s, .invalidRequest)
  | some tool =>
    -- Web IDL conversion of inputObject to the IDL `object` type.
    if !input.converts then (s, .err .typeError)
    -- "If this's has natural language properties is true, then set input to the result of
    -- serializing a JavaScript object to a JSON object string given inputObject. ... Otherwise,
    -- set input to the result of StructuredSerialize(inputObject). If this threw an exception,
    -- then return a promise rejected with that exception."
    else match input.serialize tool.nlp with
    | none => (s, .err (serializeError tool.nlp))
    | some value =>
      -- On the WebMCP parallel queue: "If targetToolMap[toolId] does not exist, then ... reject
      -- promise with a "NotFoundError" DOMException"
      match lookup s tool.source tool.id with
      | none => (s, .err .notFound)
      | some d =>
        -- "If tool is exposed to an origin given targetOrigin, tool definition's exposed
        -- origins, and callerOrigin returns false, then ... reject promise with a
        -- "NotFoundError" DOMException"
        if !toolIsExposed (docOrigin s tool.source) d.exposedOrigins (docOrigin s tool.realm) then
          (s, .err .notFound)
        -- Queue a task to run the tool execute steps.
        else (toolExecuteEffect s tool.source tool.id,
              completionOutcome (toolExecuteSteps s tool.source tool.id input value))

/-- The documents document `doc`'s `<iframe>` is nested in, nearest first ("ancestor
    navigables"). -/
def ancestors (s : State) (doc : Nat) : List Nat :=
  go s.docs.length doc
where
  /-- At most `fuel` steps up the tree, which is as deep as a tree of that many documents gets. -/
  go : Nat → Nat → List Nat
    | 0, _ => []
    | fuel + 1, d =>
      match (s.docs[d]?).bind (·.parent) with
      | none   => []
      | some p => p :: go fuel p

/-- Whether a tool definition "is exposed to the browser agent". The harness can't see this (it
    is the browser agent's view, not a page's), so it is only stated and proved about.
    Spec: [#is-exposed-to-the-browser-agent](https://webmachinelearning.github.io/webmcp/#is-exposed-to-the-browser-agent) -/
def exposedToBrowserAgent (s : State) (d : ToolDef) : Bool :=
  -- "If tool's natural language properties is null, then return false."
  d.properties.isSome &&
  -- "If document is not allowed to use the "tool-composition" feature, then return false."
  docAllowed s d.doc &&
  match d.composition with
  -- "If tool's composition under ancestors is "any", then return true."
  | .any => true
  -- "For each navigable ancestor of document's ancestor navigables: ... If ancestorOrigin is
  -- same origin with document's origin, then continue. If tool's composition under ancestors
  -- does not contain an origin that is same origin with ancestorOrigin, then return false."
  | .origins l =>
    (ancestors s d.doc).all fun a =>
      docOrigin s a == docOrigin s d.doc || l.contains (docOrigin s a)


/-! ### Calls that run at the same time

`Op.concurrent` starts several calls from one script and only then awaits them. Each call's
method steps run synchronously, in order. The rest of its work is enqueued on the WebMCP
parallel queue, whose steps run one at a time in the order they were enqueued, and those steps
queue tasks on the webmcp task source of the documents involved. Where the spec leaves the
relative order of those tasks open, `concurrent` gives one branch per order, and the harness
accepts any of their outcomes:

* `registerTool()` adds the tool synchronously and resolves from a queued task, so a signal
  aborted before that task runs rejects it with `AbortError`. An abort in the same script always
  comes first; one made by a tool's callback (an `unregisterSelf` tool) may come either side,
  since the callback's task and the resolving task can be on different event loops.
* A `ToolSource` has no tools when it is constructed and gets them from a task. Its `tools`
  are read once every call has settled, so they are the last ones the queue gave it.
* `Tool.execute()` looks the tool up on the queue and then queues "tool execute steps" on the
  tool's document, which look it up again when the task runs, after the script. Tool ids are
  never reused, so the call runs the tool exactly when it is still registered when its task
  runs. The queue keeps the calls in order, so the tasks for one document run in the order of
  the calls; tasks for different documents run in any order. (Documents that share an event
  loop keep the order too. The model doesn't say which documents do, so it allows either order
  there.)
* Aborting an execution's `signal` rejects its promise at once with `AbortError`. Cancelling
  is enqueued after the execution's own steps and doesn't stop the queued "tool execute steps",
  so the callback still runs and its effect still happens. -/

/-- A call of an `Op.concurrent` after the script: settled, or waiting for its tasks. -/
inductive Pending where
  /-- Settled during the script (or not a promise). -/
  | settled (o : Outcome)
  /-- A `ToolSource` constructor that threw: no `ToolSource`, no `Tool` objects. -/
  | sourceFailed (e : Err)
  /-- A registered tool's promise, with its signal; `aborted` once that signal fired during the
      script, which rejects the promise before its resolving task can run. -/
  | registered (signal : Option Nat) (aborted : Bool)
  /-- A `ToolSource`, whose `tools` are read once everything has settled. -/
  | reading (src : Source)
  /-- A `Tool.execute()` waiting for its tool execute steps; `cancelled` once its signal was
      aborted, `cancellable` if it has a signal. -/
  | executing (tool : ToolObject) (input : Input) (value : String) (cancelled cancellable : Bool)
  /-- An `execute` naming a `Tool` no earlier read returned. -/
  | invalid
  deriving Repr

/-- The synchronous part of one action, in document `doc`, given the calls started before it:
    the state after it, its pending call, and the earlier calls after it. -/
def syncAction (doc : Nat) (s : State) (ps : List Pending) : Action → State × Pending × List Pending
  | .register t sig exp =>
    match registerToolChecks s t sig exp doc with
    | some e => (s, .settled (.err e), ps)
    | none   => (addTool s t sig exp doc, .registered sig false, ps)
  | .abort g =>
    -- The abort steps reject each promise registered with `g` that hasn't settled yet.
    ((unregisterBySignal s g).1, .settled .ok, ps.map fun p => match p with
      | .registered (some g') false => if g' == g then .registered (some g') true else p
      | p => p)
  | .toolSource target fo sig =>
    match newSource s target fo sig doc with
    | .error e => ({ s with sources := s.sources ++ [none] }, .sourceFailed e, ps)
    | .ok src  => ({ s with sources := s.sources ++ [some src] }, .reading src, ps)
  | .execute call k x sg =>
    match (s.toolObjects[call]?).bind (·[k]?) with
    | none => (s, .invalid, ps)
    | some tool =>
      if !x.converts then (s, .settled (.err .typeError), ps)
      else match x.serialize tool.nlp with
      | none => (s, .settled (.err (serializeError tool.nlp)), ps)
      | some value =>
        -- "If signal is aborted, then return a promise rejected with signal's abort reason."
        if sg == .aborted then (s, .settled (.err .abort), ps)
        else (s, .executing tool x value false (sg == .live), ps)
  | .cancel k =>
    -- The abort steps: "Reject promise with signal's abort reason."
    (s, .settled .ok, ps.mapIdx fun i p => match p with
      | .executing tool x value false true =>
        if i == k then .executing tool x value true true else p
      | p => p)

/-- The script of an `Op.concurrent`: every action's synchronous part, in order. Returns the
    state at the end and the pending calls. -/
def syncPhase (doc : Nat) : State → List Pending → List Action → State × List Pending
  | s, ps, [] => (s, ps)
  | s, ps, a :: as =>
    let (s', p, ps') := syncAction doc s ps a
    syncPhase doc s' (ps' ++ [p]) as

/-- The queued "tool execute steps" of a call, if it is a `Tool.execute()` still waiting: its
    outcome, the state after it, and the registration signal its callback aborted.
    Spec: [#dom-tool-execute](https://webmachinelearning.github.io/webmcp/#dom-tool-execute)
    Spec: [#tool-execute-steps](https://webmachinelearning.github.io/webmcp/#tool-execute-steps) -/
def asyncStep (s : State) (p : Pending) : State × Option Outcome × Option Nat :=
  match p with
  | .executing tool x value cancelled _ =>
    let (s', o, g) := match lookup s tool.source tool.id with
      -- "If toolMap[toolId] does not exist, then run completionSteps given null and tool not
      -- found": whether the lookup on the queue or the task's finds it gone.
      | none => (s, Outcome.err .notFound, none)
      | some d =>
        if !toolIsExposed (docOrigin s tool.source) d.exposedOrigins (docOrigin s tool.realm) then
          (s, .err .notFound, none)
        else (callbackEffect s d, completionOutcome (invokeExecuteCallback d x value),
              callbackAborts d)
    -- A cancelled call was already rejected with the abort reason.
    (s', some (if cancelled then .err .abort else o), g)
  | _ => (s, none, none)

/-- The tasks of the waiting `Tool.execute()` calls, run in the order `order`. Returns the state
    at the end, each call's outcome, and the signals the callbacks aborted. -/
def asyncPhase (ps : List Pending) : State → List Nat →
    State × List (Nat × Outcome) × List Nat
  | s, [] => (s, [], [])
  | s, i :: is =>
    let (s', o, g) := asyncStep s (ps[i]?.getD .invalid)
    let (s'', os, gs) := asyncPhase ps s' is
    (s'', (o.map fun o => [(i, o)]).getD [] ++ os, g.toList ++ gs)

/-- Insert `x` at every position of a list. -/
def insertEverywhere (x : Nat) : List Nat → List (List Nat)
  | [] => [[x]]
  | y :: ys => (x :: y :: ys) :: (insertEverywhere x ys).map (y :: ·)

/-- Every order of a list. -/
def orders : List Nat → List (List Nat)
  | [] => [[]]
  | x :: xs => (orders xs).flatMap (insertEverywhere x)

/-- The document whose event loop runs the `i`-th call's "tool execute steps", if it is a
    `Tool.execute()` still waiting. -/
def targetOf (ps : List Pending) (i : Nat) : Option Nat :=
  match ps[i]? with
  | some (.executing tool ..) => some tool.source
  | _ => none

/-- Whether an order of the waiting calls' tasks is one the WebMCP parallel queue allows: calls
    whose tools are in the same document run in the order they were made. -/
def keepsQueueOrder (ps : List Pending) : List Nat → Bool
  | [] => true
  | i :: is =>
    is.all (fun j => !(j < i && targetOf ps j == targetOf ps i)) && keepsQueueOrder ps is

/-- Every way to pick one element of each list. -/
def choices {α : Type} : List (List α) → List (List α)
  | [] => [[]]
  | c :: cs => c.flatMap fun x => (choices cs).map (x :: ·)

/-- What the `i`-th call of an `Op.concurrent` can settle with, given the state `sA` once every
    task has run, the executions' outcomes `ex`, and the signals their callbacks aborted `gs`:
    each allowed outcome, with the `Tool` objects it returns for a `ToolSource`. -/
def callChoices (sA : State) (ex : List (Nat × Outcome)) (gs : List Nat) (i : Nat) :
    Pending → List (Outcome × Option (List ToolObject))
  | .settled o => [(o, none)]
  | .sourceFailed e => [(.threw e, some [])]
  | .registered sig ab =>
    if ab then [(.err .abort, none)]
    -- A callback aborted the signal: before or after the task that resolves the promise.
    else if (sig.map gs.contains).getD false then [(.ok, none), (.err .abort, none)]
    else [(.ok, none)]
  | .reading src =>
    let r := readSource sA src
    [(r.2, some (r.1.toolObjects.getLastD []))]
  | .executing .. => [((ex.lookup i).getD .invalidRequest, none)]
  | .invalid => [(.invalidRequest, none)]

/-- `Op.concurrent`: every allowed outcome, with the state it leaves. Each `ToolSource`'s `Tool`
    objects are added to `State.toolObjects` in the order of the actions, and a constructor that
    threw adds none, as for `toolSource`.
    Spec: [#dom-toolmanager-registertool](https://webmachinelearning.github.io/webmcp/#dom-toolmanager-registertool)
    Spec: [#dom-toolsource-toolsource](https://webmachinelearning.github.io/webmcp/#dom-toolsource-toolsource)
    Spec: [#dom-tool-execute](https://webmachinelearning.github.io/webmcp/#dom-tool-execute) -/
def concurrent (s : State) (actions : List Action) (doc : Nat) : List (State × Outcome) :=
  let (sEnd, ps) := syncPhase doc s [] actions
  if ps.any (fun p => match p with | .invalid => true | _ => false) then [(s, .invalidRequest)]
  else
    let waiting := (List.range ps.length).filter fun i =>
      match ps[i]? with | some (.executing ..) => true | _ => false
    ((orders waiting).filter (keepsQueueOrder ps)).flatMap fun order =>
      let (sA, ex, gs) := asyncPhase ps sEnd order
      (choices ((List.range ps.length).map fun i =>
          callChoices sA ex gs i (ps[i]?.getD .invalid))).map fun picked =>
        ({ sA with toolObjects := sA.toolObjects ++ picked.filterMap (·.2) },
         .all (picked.map (·.1)))

/-- One operation: every outcome the spec allows, each with the state it leaves. Every operation
    but `Op.concurrent` has exactly one. -/
def step (s : State) : Op → List (State × Outcome)
  | .register t sig exp doc          => [registerTool s t sig exp doc]
  | .registerAbortSync t sig exp doc => [registerAbortSync s t sig exp doc]
  | .abort sig                       => [unregisterBySignal s sig]
  | .toolSource target fo sig doc    => [toolSource s target fo sig doc]
  | .readTools k                     => [readTools s k]
  | .execute c i input               => [executeTool s c i input]
  | .concurrent as doc               => concurrent s as doc
  | .waitForToolsUntil arg doc       => [waitForToolsUntil s arg doc]


/-- A sequence of operations, each awaited before the next: every allowed sequence of outcomes,
    with the state it leaves. -/
def run (s : State) : List Op → List (State × List Outcome)
  | [] => [(s, [])]
  | op :: ops =>
    (step s op).flatMap fun (s', o) => (run s' ops).map fun (s'', os) => (s'', o :: os)

/-- For each operation, the outcomes the spec allows for it, from any of the states `ss`. This
    is what the oracle answers: it keeps the distinct states after each operation, not the whole
    sequences of outcomes, so it doesn't say which outcomes of one operation go with which of a
    later one. -/
def explore (ss : List State) : List Op → List (List Outcome)
  | [] => []
  | op :: ops =>
    let next := ss.flatMap (step · op)
    (next.map (·.2)).eraseDups :: explore (next.map (·.1)).eraseDups ops

end WebMCP
