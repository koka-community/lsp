/*----------------------------------------------------------------------------
   Copyright 2026, Koka-Community Authors

   Licensed under the MIT License ("The License"). You may not
   use this file except in compliance with the License. A copy of the License
   can be found in the LICENSE file at the root of this distribution.
----------------------------------------------------------------------------*/

// A language server for plain `.txt` files, as a small example of the library.
//
// - Diagnostics: a warning for lines longer than 80 characters, a hint for each TODO.
// - Hover: the word under the cursor and how often it occurs.
// - Completion: the words of the document.
// - Document symbols: lines starting with `# ` are headings.
//
//   koka -i.. -o txt-server examples/txt-server.kk
module examples/txt-server

import std/core/undiv
import lsp/server
import lsp/protocol/basic
import lsp/protocol/lifecycle
import lsp/protocol/text-sync
import lsp/protocol/diagnostics
import lsp/protocol/hover
import lsp/protocol/completion
import lsp/protocol/document-symbol

alias docs = list<(string, string)>

fun capabilities(): server-capabilities
  ServerCapabilities(
    text-document-sync = Just(text-document-sync/Kind(text-document-sync-kind/Full)),
    hover-provider = Just(hover-provider/Bool(True)),
    completion-provider = Just(CompletionOptions()),
    document-symbol-provider = Just(document-symbol-provider/Bool(True)))

fun span(line: int, from: int, to: int): range
  Range(Position(line, from), Position(line, to))

fun diagnostics(text: string): list<diagnostic>
  text.lines.map-indexed(fn(i, line) (i, line)).flatmap fn((i, line))
    val n = line.count
    val long = if n > 80 then [Diagnostic(span(i, 80, n), "line is longer than 80 characters", severity = Just(diagnostic-severity/Warning), source = Just("txt"))] else []
    val todo = match line.find("TODO")
      Just(s) ->
        val col = s.before.count
        [Diagnostic(span(i, col, col + 4), "TODO", severity = Just(diagnostic-severity/Hint), source = Just("txt"))]
      Nothing -> []
    long ++ todo

fun publish(uri: string, text: string): lsp-client ()
  notify(text-document-publish-diagnostics, PublishDiagnosticsParams(uri, diagnostics(text)))

fun is-word-char(c: char): bool
  c.is-alpha-num || c == '_' || c == '-'

fun words(text: string): list<string>
  text.list.split-by(fn(c) !c.is-word-char).filter(fn(w) !w.is-nil).map(string)

fun distinct(xs: list<string>): list<string>
  xs.foldl([], fn(acc, x) if acc.any(fn(y) y == x) then acc else Cons(x, acc)).reverse

fun split-by(cs: list<char>, sep: char -> bool): list<list<char>>
  match cs.span(fn(c) !sep(c))
    (w, Nil) -> [w]
    (w, Cons(_, rest)) -> Cons(w, rest.pretend-decreasing.split-by(sep))

// The word that touches character `col` of line `line`.
fun word-at(text: string, line: int, col: int): maybe<string>
  match text.lines.drop(line)
    Cons(l, _) ->
      val cs = l.list
      val before = cs.take(col).reverse.take-while(is-word-char).reverse
      val after = cs.drop(col).take-while(is-word-char)
      val w = (before ++ after).string
      if w.is-empty then Nothing else Just(w)
    Nil -> Nothing

fun headings(text: string): list<document-symbol>
  text.lines.map-indexed(fn(i, line) (i, line)).flatmap fn((i, line))
    if line.starts-with("# ").bool then
      val r = span(i, 0, line.count)
      [DocumentSymbol(line.list.drop(2).string, symbol-kind/Namespace, r, r)]
    else []

// Protocol values are lazy types: matching one decodes it from the JSON it arrived as, and a field is read by matching.
fun uri-of(d: text-document-identifier): div string
  match d
    TextDocumentIdentifier(uri) -> uri

pub fun main()
  var open-docs : docs := []
  fun text-of(uri: string)
    open-docs.lookup(fn(u) u == uri).default("")
  fun set-text(uri: string, text: string)
    open-docs := Cons((uri, text), open-docs.filter(fn((u, _)) u != uri))
  fun on-change(p: did-change-text-document-params)
    match p
      DidChangeTextDocumentParams(d, changes) ->
        val uri = match d { VersionedTextDocumentIdentifier(u, _) -> u }
        // Full sync: the last change holds the whole text.
        match changes.last
          Just(change) ->
            val text = match change
              text-document-content-change-event/RangeText(c) -> match c { RangeText(_, t) -> t }
              text-document-content-change-event/Text(c) -> match c { Text(t) -> t }
              text-document-content-change-event/Unknown -> ""
            set-text(uri, text)
            publish(uri, text)
          Nothing -> ()
  val on-initialize = initialize.on fn(_)
    InitializeResult(capabilities())
  val on-open = text-document-did-open.on fn(p)
    match p
      DidOpenTextDocumentParams(d) -> match d
        TextDocumentItem(uri, _, _, text) ->
          set-text(uri, text)
          publish(uri, text)
  val on-close = text-document-did-close.on fn(p)
    val uri = match p { DidCloseTextDocumentParams(d) -> d.uri-of }
    open-docs := open-docs.filter(fn((u, _)) u != uri)
    notify(text-document-publish-diagnostics, PublishDiagnosticsParams(uri, []))
  val on-hover = text-document-hover.on fn(p)
    match p
      HoverParams(d, pos) ->
        val text = text-of(d.uri-of)
        match pos
          Position(line, character) -> word-at(text, line, character).map fn(w)
            val n = text.words.filter(fn(x) x == w).length
            val msg = "**" ++ w ++ "** occurs " ++ n.show ++ " time" ++ (if n == 1 then "" else "s")
            Hover(contents/MarkupContent(MarkupContent(markup-kind/Markdown, msg)))
  val on-completion = text-document-completion.on fn(p)
    match p
      CompletionParams(d) ->
        val items = text-of(d.uri-of).words.distinct.map(fn(w) CompletionItem(w, kind = Just(completion-item-kind/Text)))
        Just(text-document-completion-result/ItemList(items))
  val on-symbols = text-document-document-symbol.on fn(p)
    match p
      DocumentSymbolParams(d) -> Just(text-document-document-symbol-result/DocumentSymbol(headings(text-of(d.uri-of))))
  serve-stdio([on-initialize, on-open, text-document-did-change.on(on-change), on-close, on-hover, on-completion, on-symbols])
