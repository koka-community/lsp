// The workloads over the generated t-json API.
module bt

import lsp/internal/json
import lsp/t-json
import lsp/protocol/completion

fun kind-code(k: completion-item-kind): int
  match k.view
    completion-item-kind/Text -> 1
    completion-item-kind/Method -> 2
    completion-item-kind/Function -> 3
    completion-item-kind/Variable -> 6
    completion-item-kind/Keyword -> 14
    _ -> 0

fun doc-len(t: tooltip): int
  t.cases(markup-content = fn(m) m.value'.count, string = fn(s) s.count)

// Reads the label, kind and documentation of every item.
pub fun read(j: json): int
  val l : completion-list = unsafe/t-json(j)
  l.items.foldl(0) fn(acc, it)
    acc + it.label.count + it.kind.map(kind-code).default(0) + it.documentation.map(doc-len).default(0)

pub fun read-twice(j: json): int
  val l : completion-list = unsafe/t-json(j)
  fun pass()
    l.items.foldl(0) fn(acc, it)
      acc + it.label.count + it.kind.map(kind-code).default(0) + it.documentation.map(doc-len).default(0)
  pass() + pass()

pub fun build(n: int): string
  val items = list(1, n).map fn(i)
    val doc = if i % 2 == 0 then markup-content(markup-kind/markdown, "doc " ++ i.show).tooltip else ("doc " ++ i.show).tooltip
    completion-item("item" ++ i.show, kind = Just(completion-item-kind/function), detail = Just("detail"), documentation = Just(doc))
  unsafe/json(completion-list(False, items)).show

pub fun roundtrip(j: json): string
  val l : completion-list = unsafe/t-json(j)
  unsafe/json(l).show

// Only the required label: no optional field or union, so no shape check on read.
pub fun read-labels(j: json): int
  val l : completion-list = unsafe/t-json(j)
  l.items.foldl(0) fn(acc, it) acc + it.label.count

// The same reads as `read`, trusting the up-front validation as the lazy version does:
// optional fields and the union are told apart by the JSON value's kind, without the shape table.
pub fun read-trusting(j: json): int
  val l : completion-list = unsafe/t-json(j)
  l.items.foldl(0) fn(acc, it)
    val o = unsafe/json(it)
    val kind = match o.field("kind") { Just(JSInt(i)) -> i; _ -> 0 }
    val doc = match o.field("documentation")
      Just(JSString(s)) -> s.count
      Just(m) -> match m.field("value") { Just(JSString(v)) -> v.count; _ -> 0 }
      Nothing -> 0
    acc + it.label.count + (if kind == 3 then 3 else kind) + doc
