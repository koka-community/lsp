// The workloads over the hand-written lazy-constructor API.
module bl

import std/core/undiv
import lsp/internal/json
import lz

fun doc-len(t: tooltip): div int
  match t
    Plain(s) -> s.count
    Markup(m) -> match m
      MarkupContent(_, v) -> v.count

fun pass(l: completion-list): div int
  match l
    CompletionList(_, items) -> items.foldl(0) fn(acc, it)
      match it
        CompletionItem(label, kind, _, doc) -> acc + label.count + kind.map(code).default(0) + doc.map(doc-len).default(0)

pub fun read(j: json): div int
  pass(decode(j))

pub fun read-twice(j: json): div int
  val l = decode(j)
  pass(l) + pass(l)

pub fun build(n: int): div string
  val items = list(1, n).map fn(i)
    val doc = if i % 2 == 0 then Markup(MarkupContent(Markdown, "doc " ++ i.show)) else Plain("doc " ++ i.show)
    CompletionItem("item" ++ i.show, kind = Just(completion-item-kind/Function), detail = Just("detail"), documentation = Just(doc))
  CompletionList(False, items).encode.show

// Unchanged: the list was never forced, so encoding returns the received JSON.
pub fun roundtrip(j: json): div string
  decode(j).encode.show

// After reading every item, encoding rebuilds the JSON of every forced value.
pub fun roundtrip-read(j: json): div string
  val l = decode(j)
  val _ = pass(l)
  l.encode.show

pub fun read-labels(j: json): div int
  match decode(j)
    CompletionList(_, items) -> items.foldl(0) fn(acc, it)
      match it
        CompletionItem(label) -> acc + label.count
