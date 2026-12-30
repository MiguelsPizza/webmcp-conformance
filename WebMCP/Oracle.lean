import Lean.Data.Json
import WebMCP.Model

/-!
# The oracle's wire format

Parsing of the JSON operations the harness sends, and rendering of the outcomes it reads back.
`Main.lean` runs these over stdin. Malformed input is an error, never a default.
-/
namespace WebMCP.Oracle

open Lean

/-- A required member. -/
def field (j : Json) (k : String) : Except String Json :=
  match j.getObjVal? k with
  | .ok v => pure v
  | .error _ => throw s!"missing member {k} in {j.compress}"

/-- A required member that may be null. -/
def nullable (j : Json) (k : String) : Except String (Option Json) := do
  let v ← field j k
  pure (if v.isNull then none else some v)

/-- Parse a schema member's wire value. -/
def parseSchema : String → Except String Schema
  | "absent" => pure .absent | "object" => pure .object | "viaToJSON" => pure .viaToJSON
  | "toJSONArray" => pure .toJSONArray | "unserializable" => pure .unserializable
  | "nonObject" => pure .nonObject | "toJSONNumber" => pure .toJSONNumber
  | "toJSONNull" => pure .toJSONNull
  | s => throw s!"bad schema {s}"

/-- Parse a behavior's wire value. -/
def parseBehavior : String → Except String Behavior
  | "echo" => pure .echo | "keys" => pure .keys | "reject" => pure .reject
  | "throwSync" => pure .throwSync | "returnUndefined" => pure .returnUndefined
  | "returnText" => pure .returnText | "returnEmpty" => pure .returnEmpty
  | "returnNull" => pure .returnNull | "returnNumber" => pure .returnNumber
  | "returnCyclic" => pure .returnCyclic | "returnFunction" => pure .returnFunction
  | "unregisterSelf" => pure .unregisterSelf
  | s => throw s!"bad behavior {s}"

/-- Parse an input's wire value: `obj:<n>`, `fn:<n>`, `omitted`, `undefined`, `null`,
    `toJSONNumber`, `toJSONNull`, `toJSONArray` or `cyclic`. -/
def parseInput (s : String) : Except String Input :=
  match s.splitOn ":" with
  | ["obj", n] => (Input.obj ·) <$> (n.toNat?.elim (throw s!"bad input {s}") pure)
  | ["fn", n] => (Input.withFunction ·) <$> (n.toNat?.elim (throw s!"bad input {s}") pure)
  | ["omitted"] => pure .omitted
  | ["undefined"] => pure .undefined
  | ["null"] => pure .null
  | ["toJSONNumber"] => pure .toJSONNumber
  | ["toJSONNull"] => pure .toJSONNull
  | ["toJSONArray"] => pure .toJSONArray
  | ["cyclic"] => pure .cyclic
  | _ => throw s!"bad input {s}"

/-- A member that may be absent, read with `f` when present. -/
def optional {α : Type} (j : Json) (k : String) (dflt : α) (f : Json → Except String α) :
    Except String α :=
  match j.getObjVal? k with
  | .ok v => f v
  | .error _ => pure dflt

/-- Parse an origin argument's wire value: `origin:<n>`, `path:<n>`, `invalid`, `insecure` or
    `star`. -/
def parseOriginArg (s : String) : Except String OriginArg :=
  match s.splitOn ":" with
  | ["origin", n] => (OriginArg.origin ·) <$> (n.toNat?.elim (throw s!"bad origin {s}") pure)
  | ["path", n] => (OriginArg.withPath ·) <$> (n.toNat?.elim (throw s!"bad origin {s}") pure)
  | ["invalid"] => pure .invalid
  | ["insecure"] => pure .insecure
  | ["star"] => pure .star
  | _ => throw s!"bad origin {s}"

/-- Parse an optional list of origin arguments (`exposedToOrigins`,
    `composedUnderAncestorOrigins`, `fromOrigins`); absent is empty, which the spec treats the
    same way. -/
def parseOriginArgs (j : Json) (k : String) : Except String (List OriginArg) :=
  optional j k [] fun v => do
    (← v.getArr?).toList.mapM fun e => do parseOriginArg (← e.getStr?)

/-- Parse the optional `doc` member: the document an operation runs in, 0 when absent. -/
def parseDoc (j : Json) : Except String Nat :=
  optional j "doc" 0 fun v => do
    let d ← v.getNat?
    if d < harnessDocs.length then pure d else throw s!"bad doc {d}"

/-- Parse the `exposedToOrigins` and `composedUnderAncestorOrigins` members of a register
    operation. -/
def parseExposure (j : Json) : Except String Exposure := do
  pure { exposedToOrigins := ← parseOriginArgs j "exposedToOrigins",
         composedUnderAncestorOrigins := ← parseOriginArgs j "composedUnderAncestorOrigins" }

/-- Parse the optional `signal` member; absent and null both mean no signal. -/
def parseSignal (j : Json) : Except String (Option Nat) :=
  optional j "signal" none fun v => if v.isNull then pure none else some <$> v.getNat?

/-- Parse the `target` of a `ToolSource`: a document of the frame tree, or the number of
    documents, which stands for a window whose browsing context was discarded. -/
def parseTarget (j : Json) : Except String Nat := do
  let d ← (← field j "target").getNat?
  if d ≤ harnessDocs.length then pure d else throw s!"bad target {d}"

/-- Parse an annotations dictionary; an omitted hint takes its IDL default, `"unknown"`. -/
def parseAnnotations (j : Json) : Except String Annotations := do
  let hint (k : String) : Except String String :=
    match j.getObjVal? k with
    | .ok v => v.getStr?
    | .error _ => pure "unknown"
  pure { effect := ← hint "effectHint", outputTrust := ← hint "outputTrustHint",
         audience := ← hint "audienceHint" }

/-- Parse the `naturalLanguageProperties` members of a register operation. -/
def parseProperties (j : Json) : Except String NaturalLanguageProperties := do
  pure {
    title := ← (← nullable j "title").mapM (·.getStr?),
    description := ← (← nullable j "description").mapM (·.getStr?),
    inputSchema := ← parseSchema (← (← field j "inputSchema").getStr?),
    outputSchema := ← parseSchema (← (← field j "outputSchema").getStr?),
    annotations := ← (← nullable j "annotations").mapM parseAnnotations }

/-- Parse the tool members of a register operation. The members of `naturalLanguageProperties`
    sit beside `name`; `nlp: false` registers the tool without `naturalLanguageProperties`, and
    those members are then not read. -/
def parseTool (j : Json) : Except String ToolManagerTool := do
  let nlp ← optional j "nlp" true (·.getBool?)
  pure {
    name := ← (← field j "name").getStr?,
    naturalLanguageProperties := ← if nlp then some <$> parseProperties j else pure none,
    behavior := ← parseBehavior (← (← field j "behavior").getStr?) }

/-- Parse an execution signal's wire value: `none`, `live` or `aborted`. -/
def parseExecSignal : String → Except String ExecSignal
  | "none" => pure .none | "live" => pure .live | "aborted" => pure .aborted
  | s => throw s!"bad execution signal {s}"

/-- Parse a `waitForToolsUntil()` argument's wire value. -/
def parseReadinessArg : String → Except String ReadinessArg
  | "missing" => pure .missing | "fulfilled" => pure .fulfilled | "rejected" => pure .rejected
  | "pending" => pure .pending | "value" => pure .value
  | s => throw s!"bad waitForToolsUntil argument {s}"

/-- Parse one action of a `concurrent` operation. -/
def parseAction (j : Json) : Except String Action := do
  match ← (← field j "act").getStr? with
  | "register" =>
    pure (.register (← parseTool j) (← (← nullable j "signal").mapM (·.getNat?))
      (← parseExposure j))
  | "abort" => pure (.abort (← (← field j "signal").getNat?))
  | "toolSource" =>
    pure (.toolSource (← parseTarget j) (← parseOriginArgs j "fromOrigins") (← parseSignal j))
  | "execute" =>
    pure (.execute (← (← field j "call").getNat?) (← (← field j "index").getNat?)
      (← parseInput (← (← field j "input").getStr?))
      (← parseExecSignal (← (← field j "signal").getStr?)))
  | "cancel" => pure (.cancel (← (← field j "target").getNat?))
  | a => throw s!"bad action {a}"

/-- Parse one operation. -/
def parseOp (j : Json) : Except String Op := do
  match ← (← field j "op").getStr? with
  | "register" =>
    pure (.register (← parseTool j) (← (← nullable j "signal").mapM (·.getNat?))
      (← parseExposure j) (← parseDoc j))
  | "registerAbortSync" =>
    pure (.registerAbortSync (← parseTool j) (← (← field j "signal").getNat?)
      (← parseExposure j) (← parseDoc j))
  | "abort" => pure (.abort (← (← field j "signal").getNat?))
  | "toolSource" =>
    pure (.toolSource (← parseTarget j) (← parseOriginArgs j "fromOrigins") (← parseSignal j)
      (← parseDoc j))
  | "readTools" => pure (.readTools (← (← field j "source").getNat?))
  | "execute" =>
    -- `doc` is the document whose script makes the call. The spec's caller document is the one
    -- the `Tool` was created for, so the model doesn't read it.
    discard (parseDoc j)
    pure (.execute (← (← field j "call").getNat?) (← (← field j "index").getNat?)
      (← parseInput (← (← field j "input").getStr?)))
  | "waitForToolsUntil" =>
    pure (.waitForToolsUntil (← parseReadinessArg (← (← field j "arg").getStr?)) (← parseDoc j))
  | "concurrent" =>
    pure (.concurrent (← (← (← field j "actions").getArr?).toList.mapM parseAction) (← parseDoc j))
  | o => throw s!"bad op {o}"

/-- Parse one line: a JSON array of operations. -/
def parseLine (line : String) : Except String (List Op) := do
  let arr ← (← Json.parse line).getArr?
  arr.toList.mapM parseOp

/-- The outcomes of a line, as the JSON array of strings the harness reads: for each operation,
    its outcome, or `any:[...]` when the spec allows several (`renderSet`). -/
def renderOutcomes (outcomes : List (List Outcome)) : String :=
  (Json.arr (outcomes.map (Json.str ∘ renderSet)).toArray).compress

end WebMCP.Oracle
