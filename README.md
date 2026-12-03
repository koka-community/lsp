# lsp

The Language Server Protocol for Koka, generated from the protocol's meta model (`spec/metaModel.json`, LSP 3.17).

```koka
import lsp/server
import lsp/protocol/lifecycle
import lsp/protocol/hover

pub fun main()
  val on-initialize = initialize.on fn(_)
    InitializeResult(ServerCapabilities(hover-provider = Just(hover-provider/Bool(True))))
  val on-hover = text-document-hover.on fn(p)
    match p
      HoverParams(_, pos) -> match pos
        Position(line) -> Just(Hover(contents/MarkupContent(MarkupContent(markup-kind/Markdown, "line " ++ line.show))))
  serve-stdio([on-initialize, on-hover])
```

`examples/txt-server.kk` is a complete server for plain text files: diagnostics, hover, completion and document symbols.

## Lazy values, not JSON

Every structure and union is a Koka `lazy type`.
A value received from the client holds the JSON it arrived as, and is decoded one level at a time when it is first matched; the decoded value replaces the suspended one.
JSON is an implementation detail: the suspended form holds an abstract `wire`, which only `unsafe/` functions make or read.

- **Structures** have one constructor with the protocol's field order. Optional fields are `maybe` parameters that default to `Nothing`: `Diagnostic(r, "msg", severity = Just(diagnostic-severity/Warning))`. A field is read by matching: `match d { Diagnostic(range, message) -> ... }`.
- **Unions** have one constructor per alternative, qualified by the union's name, and `Unknown` with the raw JSON for a value that matches none (a newer protocol version's):

  ```koka
  match change
    text-document-content-change-event/RangeText(c) -> ...
    text-document-content-change-event/Text(c) -> ...
    text-document-content-change-event/Unknown -> ...
  ```
- **Enumerations** are plain types with one constructor per value (`symbol-kind/Namespace`), and `Other` for a value this model lacks.
- Every type has `encode`; a value that was never matched is sent back as the JSON it arrived as.
- **Messages** are typed descriptors: `text-document-hover : request<hover-params, maybe<hover>>`. `lsp/server` checks a request's params against their shape before the handler runs, and answers ill-shaped params with an InvalidParams error, so matching never meets a missing field.

Matching a lazy type has the `div` effect in Koka, and a lazy constructor can only be matched as the outermost pattern, so nested values take one `match` each.
Field names that are Koka keywords get a prime: `value'`, `type'`.

`experiments/lazy` measures this design against the typed-JSON accessors it replaced, which are kept on the `t-json` branch.

## Modules

- `lsp/protocol/<area>`: the types, codecs and messages of one feature area (`hover`, `completion`, `text-sync`, `diagnostics`, ...); initialization is in `lifecycle`, which re-exports `client-capabilities` and `server-capabilities`. Import only the areas a server implements. The declarations themselves are in `lsp/protocol/types/<area>`, which the area module re-exports.
- `lsp/protocol/basic`: the types that several areas share, re-exported from `lsp/protocol/basic/<group>` (`text-document`, `edit`, `diagnostic`, `notebook`, `kind`, `general`). Every area module re-exports it.
- `lsp/protocol`: every area.
- `lsp/server`: the message loop; `lsp/stdio`: the stdio transport.
- `lsp/t-json`: the typed JSON wrapper and `lsp-any`.

## Regenerating

```sh
koka -i. -e tools/generate.kk
```

`spec/SOURCE` names the release of `microsoft/vscode-languageserver-node` the meta model comes from (MIT, Microsoft).
Proposed (unreleased) parts of the protocol are left out.

## Testing

```sh
koka -i. -o txt-server examples/txt-server.kk
python3 test/txt-server-test.py ./txt-server
```
