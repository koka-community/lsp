# lsp

The Language Server Protocol for Koka, generated from the protocol's meta model (`spec/metaModel.json`, LSP 3.17).

```koka
import lsp/server
import lsp/protocol/lifecycle
import lsp/protocol/hover

pub fun main()
  serve-stdio([
    initialize.on fn(_)
      initialize-result(server-capabilities(hover-provider = Just(True.hover-provider))),
    text-document-hover.on fn(p)
      Just(hover(markup-content(markup-kind/markdown, "line " ++ p.position.line.show).contents))
  ])
```

`examples/txt-server.kk` is a complete server for plain text files: diagnostics, hover, completion and document symbols.

## Typed values, not JSON

Every protocol type is a typed JSON value: `alias position = t-json<json-position>`, where `json-position` is an empty tag type.
JSON is an implementation detail; no public type outside `unsafe/` functions mentions it.

- **Structures** have a smart constructor and one accessor per field. Optional fields are `maybe` parameters that default to `Nothing`: `diagnostic(r, "msg", severity = Just(diagnostic-severity/warning))`, `d.severity`.
- **Unions** have one injection per alternative (`m.contents` makes a `markup-content` the `contents` of a hover; the qualified name is `markup-content/contents`), a `view` sum type for an ordinary `match`, and `cases` with one named callback per alternative, so a missing case is a compile error:

  ```koka
  change.cases(range-text = fn(c) c.text, text = fn(c) c.text)
  match contents.view
    MarkupContent(m) -> m.value'
    _ -> ""
  ```
- **Enumerations** have one constant per value (`symbol-kind/namespace`) and a `view`.
- View constructors are qualified by their type (`contents/MarkupContent`, `diagnostic-severity/Warning`), so a `match` on a view writes just `MarkupContent(m)`.
- **Messages** are typed descriptors: `text-document-hover : request<hover-params, maybe<hover>>`. `lsp/server` checks a request's params against their shape before the handler runs, and answers ill-shaped params with an InvalidParams error.

Field names that are Koka keywords get a prime: `value'`, `type'`.

## Modules

- `lsp/protocol/<area>`: the types, constructors, accessors and messages of one feature area (`hover`, `completion`, `text-sync`, `diagnostics`, ...); initialization is in `lifecycle`, which re-exports `client-capabilities` and `server-capabilities`. Import only the areas a server implements.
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
