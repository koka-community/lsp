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
  server-capabilities(
    text-document-sync = Just(text-document-sync-kind/full.text-document-sync-kind/server-capabilities-text-document-sync),
    hover-provider = Just(True.bool/server-capabilities-hover-provider),
    completion-provider = Just(completion-options()),
    document-symbol-provider = Just(True.bool/server-capabilities-document-symbol-provider))

fun diagnostics(text: string): list<diagnostic>
  text.lines.map-indexed(fn(i, line) (i, line)).flatmap fn((i, line))
    val n = line.count
    val long = if n > 80 then [diagnostic(range(position(i, 80), position(i, n)), "line is longer than 80 characters", severity = Just(diagnostic-severity/warning), source = Just("txt"))] else []
    val todo = match line.find("TODO")
      Just(s) ->
        val col = s.before.count
        [diagnostic(range(position(i, col), position(i, col + 4)), "TODO", severity = Just(diagnostic-severity/hint), source = Just("txt"))]
      Nothing -> []
    long ++ todo

fun publish(uri: string, text: string): lsp-client ()
  notify(text-document-publish-diagnostics, publish-diagnostics-params(uri, diagnostics(text)))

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
      val r = range(position(i, 0), position(i, line.count))
      [document-symbol(line.list.drop(2).string, symbol-kind/namespace, r, r)]
    else []

pub fun main()
  var open-docs : docs := []
  fun text-of(uri: string)
    open-docs.lookup(fn(u) u == uri).default("")
  fun set-text(uri: string, text: string)
    open-docs := Cons((uri, text), open-docs.filter(fn((u, _)) u != uri))
  fun on-change(p: did-change-text-document-params)
    val uri = p.text-document.uri
    // Full sync: the last change holds the whole text.
    match p.content-changes.last
      Just(change) ->
        val text = change.cases(range-text = fn(c) c.text, text = fn(c) c.text)
        set-text(uri, text)
        publish(uri, text)
      Nothing -> ()
  val on-initialize = initialize.on fn(_)
    initialize-result(capabilities())
  val on-open = text-document-did-open.on fn(p)
    val d = p.text-document
    set-text(d.uri, d.text)
    publish(d.uri, d.text)
  val on-close = text-document-did-close.on fn(p)
    val uri = p.text-document.uri
    open-docs := open-docs.filter(fn((u, _)) u != uri)
    notify(text-document-publish-diagnostics, publish-diagnostics-params(uri, []))
  val on-hover = text-document-hover.on fn(p)
    val text = text-of(p.text-document.uri)
    val pos = p.position
    word-at(text, pos.line, pos.character).map fn(w)
      val n = text.words.filter(fn(x) x == w).length
      val msg = "**" ++ w ++ "** occurs " ++ n.show ++ " time" ++ (if n == 1 then "" else "s")
      hover(markup-content(markup-kind/markdown, msg).markup-content/hover-contents)
  val on-completion = text-document-completion.on fn(p)
    val items = text-of(p.text-document.uri).words.distinct.map(fn(w) completion-item(w, kind = Just(completion-item-kind/text)))
    Just(items.completion-item-list/text-document-completion-result)
  val on-symbols = text-document-document-symbol.on fn(p)
    Just(headings(text-of(p.text-document.uri)).document-symbol-list/text-document-document-symbol-result)
  serve-stdio([on-initialize, on-open, text-document-did-change.on(on-change), on-close, on-hover, on-completion, on-symbols])
