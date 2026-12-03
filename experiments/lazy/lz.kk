// A hand-written lazy-constructor version of the types behind a completion list, to compare with the generated t-json API.
// Each type has its ordinary constructors, which build values, and one lazy constructor holding received JSON, which a match decodes one level of.
// Lazy bodies must be total, so they decode ill-shaped JSON to defaults; the server checks shapes before decoding, so validated values never take that path.
module lz

import lsp/internal/json

fun int-at(j: json, k: string): int
  match j.field(k) { Just(JSInt(i)) -> i; _ -> 0 }
fun str-at(j: json, k: string): string
  match j.field(k) { Just(JSString(s)) -> s; _ -> "" }
fun bool-at(j: json, k: string): bool
  match j.field(k) { Just(JSBool(b)) -> b; _ -> False }
fun opt-str(j: json, k: string): maybe<string>
  match j.field(k) { Just(JSString(s)) -> Just(s); _ -> Nothing }

pub type markup-kind
  PlainText
  Markdown

fun markup-kind/decode(j: maybe<json>): markup-kind
  match j { Just(JSString("markdown")) -> Markdown; _ -> PlainText }
fun markup-kind/encode(k: markup-kind): json
  match k { PlainText -> JSString("plaintext"); Markdown -> JSString("markdown") }

pub type completion-item-kind
  completion-item-kind/Text
  completion-item-kind/Method
  completion-item-kind/Function
  completion-item-kind/Variable
  completion-item-kind/Keyword
  completion-item-kind/Other(value: int)

fun completion-item-kind/decode(i: int): completion-item-kind
  match i { 1 -> completion-item-kind/Text; 2 -> completion-item-kind/Method; 3 -> completion-item-kind/Function; 6 -> completion-item-kind/Variable; 14 -> completion-item-kind/Keyword; _ -> completion-item-kind/Other(i) }
pub fun completion-item-kind/code(k: completion-item-kind): int
  match k { completion-item-kind/Text -> 1; completion-item-kind/Method -> 2; completion-item-kind/Function -> 3; completion-item-kind/Variable -> 6; completion-item-kind/Keyword -> 14; completion-item-kind/Other(i) -> i }

pub lazy type markup-content
  pub MarkupContent(kind: markup-kind, value: string)
  lazy MarkupContentJson(j: json, p1: pad = Pad) ->
    MarkupContent(markup-kind/decode(j.field("kind")), str-at(j, "value"))

// A union: one ordinary constructor per alternative, so a user matches it directly.
pub lazy type tooltip
  pub Plain(s: string)
  pub Markup(m: markup-content)
  lazy TooltipJson(j: json) ->
    match j
      JSString(s) -> Plain(s)
      _ -> Markup(MarkupContentJson(j))

pub lazy type completion-item
  pub CompletionItem(label: string, kind: maybe<completion-item-kind> = Nothing, detail: maybe<string> = Nothing, documentation: maybe<tooltip> = Nothing, sort-text: maybe<string> = Nothing)
  lazy CompletionItemJson(j: json, p1: pad = Pad, p2: pad = Pad, p3: pad = Pad, p4: pad = Pad, p5: pad = Pad, p6: pad = Pad, p7: pad = Pad, p8: pad = Pad) ->
    CompletionItem(str-at(j, "label"),
                   match j.field("kind") { Just(JSInt(i)) -> Just(completion-item-kind/decode(i)); _ -> Nothing },
                   opt-str(j, "detail"),
                   match j.field("documentation") { Just(d) -> Just(TooltipJson(d)); _ -> Nothing },
                   opt-str(j, "sortText"))

pub lazy type completion-list
  pub CompletionList(is-incomplete: bool, items: list<completion-item>)
  lazy CompletionListJson(j: json, p1: pad = Pad) ->
    CompletionList(bool-at(j, "isIncomplete"), match j.field("items") { Just(JSList(xs)) -> xs.map(fn(x) CompletionItemJson(x)); _ -> [] })

pub fun completion-list/decode(j: json): completion-list
  CompletionListJson(j)

// Encoding hands back the received JSON of a value that was never forced, and builds JSON only for values a program constructed or forced.
fun markup-content/encode(m: markup-content): div json
  lazy match m
    MarkupContentJson(j) -> j
    _ -> match m
      MarkupContent(k, v) -> JSObj([("kind", k.encode), ("value", JSString(v))])

fun tooltip/encode(t: tooltip): div json
  lazy match t
    TooltipJson(j) -> j
    _ -> match t
      Plain(s) -> JSString(s)
      Markup(m) -> m.encode

fun completion-item/encode(c: completion-item): div json
  lazy match c
    CompletionItemJson(j) -> j
    _ -> match c
      CompletionItem(l, k, d, doc, st) ->
        JSObj([("label", JSString(l))] ++ k.map(fn(x) ("kind", JSInt(x.code))).list ++ d.map(fn(x) ("detail", JSString(x))).list ++
              doc.map(fn(x) ("documentation", x.encode)).list ++ st.map(fn(x) ("sortText", JSString(x))).list)

pub fun completion-list/encode(c: completion-list): div json
  lazy match c
    CompletionListJson(j) -> j
    _ -> match c
      CompletionList(inc, items) -> JSObj([("isIncomplete", JSBool(inc)), ("items", JSList(items.map(fn(x) x.encode)))])
