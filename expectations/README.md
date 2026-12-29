# Expected divergences

`<family>.json` lists the divergences from the model that are known and tracked for one target family (`chromium`, `polyfill`). The harness loads the file for the target it runs, unless given `--expectations <file>` or `--no-expectations`.

```json
{
  "id": "polyfill-input-schema-type-object-first",
  "description": "What the implementation does instead, and why.",
  "spec": "https://webmachinelearning.github.io/webmcp/#serialize-a-tool-schema",
  "status": "possible-spec-issue",
  "versions": "<0.3.0",
  "match": { "op": ["register", "registerAbortSync"], "where": { "inputSchema": "toJSONArray" },
             "want": "^err:(AbortError|SecurityError)$", "actual": "^err:TypeError$" }
}
```

- `issue` or `spec`: the issue or pull request tracking it, or, for one nobody has filed yet, the spec section it departs from.
- `status`: `open-spec-question` (an open issue says the spec may change), `possible-spec-issue` (the implementation does what the spec may mean, but no issue is filed yet), `implementation-lag` (the implementation predates a spec change and a fix exists) or `implementation-bug` (the implementation disagrees with the current spec and no fix exists yet).
- `versions` (optional): the implementation versions it applies to, as `<`, `<=`, `>`, `>=` or `=` and a dotted version, compared with Chromium's `browser.version()` or the polyfill's `package.json` version.
- `match`: an outcome `got` for operation `op` (a name or a list), where the model says `want`, is this divergence when want matches the regex `want` (optional) and got the regex `actual`. Instead of `actual`, `rewrite` lists replacements, such as `{ "from": "^result:\"(.+)\"$", "to": "result:$1" }`: the divergence matches when applying each to `want` in order, as `want.replace(new RegExp(from, flags), to)`, gives exactly `got`. Outcomes are in the corpus form (`corpus/README.md`).
  - `where` (optional): fields the operation must have, such as `{"doc": 4}`.
  - `after` (optional): a list of field sets, each of which some earlier operation, or an action of an earlier `concurrent` operation, must have, such as `{"act": "cancel"}`.
  - Where the model allows several outcomes (`any:[...]`), got matches if it matches one of them. A `concurrent` operation's outcomes (`all:[...]`) are matched action by action, each as an operation of its action's kind (`act`) in the concurrent operation's document; when a `stop` entry explains one action, the others may differ too.

An expected divergence is counted under its id and the trace is compared on, as if the outcomes agreed. Any other divergence is unexpected: it ends that trace's comparison, and the run exits non-zero. So a run passes when the only differences are ones listed here, and a listed one that stops occurring shows up as a zero count.

Only divergences that leave the model and the implementation in the same state belong here as plain entries. For example, an implementation accepting an `outputSchema` the spec rejects registers a tool the model doesn't have, so every later `ToolSource` would differ too; it stays unexpected. A divergence that does leave the states apart can be listed with `"stop": true` when its conditions pin it down: it is counted under its id and ends that trace's comparison without failing the run, since what follows can't be compared.
