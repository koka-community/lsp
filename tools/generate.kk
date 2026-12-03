/*----------------------------------------------------------------------------
   Copyright 2026, Koka-Community Authors

   Licensed under the MIT License ("The License"). You may not
   use this file except in compliance with the License. A copy of the License
   can be found in the LICENSE file at the root of this distribution.
----------------------------------------------------------------------------*/

// Generates `lsp/protocol/*` from the protocol's `spec/metaModel.json`.
//
//   koka -e tools/generate.kk
//
// Every protocol type becomes a tag type plus an alias of `t-json`, in the module of the one area that uses it, or `basic`.
// Structures get a smart constructor (optional fields are `maybe` parameters defaulting to `Nothing`) and one accessor per field.
// Unions get one injection per alternative, a `view` sum type for `match`, and `cases` with one named callback per alternative.
// Enumerations get one constant per value and a `view`.
// Constructors, accessors and message descriptors are split into one module per feature area, so a server imports only the areas it implements.
module tools/generate

import std/os/file
import std/os/path
import std/os/dir
import std/core/undiv
import lsp/internal/json

//----------------------------------------------------------------------
// the meta model
//----------------------------------------------------------------------

type mtype
  MBase(name: string)
  MRef(name: string)
  MArr(elem: mtype)
  MMap(value: mtype)
  MOr(items: list<mtype>)
  MAnd
  MTuple(items: list<mtype>)
  MLit(props: list<prop>)
  MStrLit(s: string)
  MIntLit(i: int)
  MBoolLit(b: bool)

struct prop
  name: string
  typ: mtype
  optional: bool
  documentation: string

struct mstruct
  name: string
  supers: list<string>
  props: list<prop>
  documentation: string

struct menum
  name: string
  is-string: bool
  values: list<(string, json, string)>
  custom: bool
  documentation: string

struct malias
  name: string
  typ: mtype
  documentation: string

struct mmsg
  method: string
  params: maybe<mtype>
  result: maybe<mtype>
  is-request: bool
  documentation: string

struct model
  structs: list<mstruct>
  enums: list<menum>
  aliases: list<malias>
  msgs: list<mmsg>

fun get(j: json, k: string): json
  j.field(k).default(JSNull)

fun str(j: json): string
  match j { JSString(s) -> s; _ -> "" }

fun items(j: json): list<json>
  match j { JSList(xs) -> xs; _ -> [] }

fun flag(j: json, k: string): bool
  match j.field(k) { Just(JSBool(b)) -> b; _ -> False }

fun live(js: list<json>): list<json>
  js.filter(fn(j) !j.flag("proposed"))

fun to-mtype(j: json): div mtype
  match j.get("kind").str
    "base" -> MBase(j.get("name").str)
    "reference" -> MRef(j.get("name").str)
    "array" -> MArr(j.get("element").to-mtype)
    "map" -> MMap(j.get("value").to-mtype)
    "or" -> MOr(j.get("items").items.map(to-mtype))
    "tuple" -> MTuple(j.get("items").items.map(to-mtype))
    "literal" -> MLit(j.get("value").get("properties").to-props)
    "stringLiteral" -> MStrLit(j.get("value").str)
    "integerLiteral" -> MIntLit(match j.get("value") { JSInt(i) -> i; _ -> 0 })
    "booleanLiteral" -> MBoolLit(j.flag("value"))
    _ -> MAnd

fun to-props(j: json): div list<prop>
  j.items.live.map fn(p)
    Prop(p.get("name").str, p.get("type").to-mtype, p.flag("optional"), p.get("documentation").str)

fun to-model(j: json): div model
  val structs = j.get("structures").items.live.map fn(s)
    Mstruct(s.get("name").str,
            (s.get("extends").items ++ s.get("mixins").items).map(fn(t) t.get("name").str),
            s.get("properties").to-props, s.get("documentation").str)
  val enums = j.get("enumerations").items.live.map fn(e)
    Menum(e.get("name").str, e.get("type").get("name").str == "string",
          e.get("values").items.live.map(fn(v) (v.get("name").str, v.get("value"), v.get("documentation").str)),
          e.flag("supportsCustomValues"), e.get("documentation").str)
  val aliases = j.get("typeAliases").items.live.map fn(a)
    Malias(a.get("name").str, a.get("type").to-mtype, a.get("documentation").str)
  fun msg(m: json, req: bool): div mmsg
    fun opt(k: string): div maybe<mtype>
      match m.field(k) { Just(JSObj(fs)) -> Just(JSObj(fs).to-mtype); _ -> Nothing }
    Mmsg(m.get("method").str, opt("params"), opt("result"), req, m.get("documentation").str)
  val msgs = j.get("requests").items.live.map(fn(m) msg(m, True)) ++ j.get("notifications").items.live.map(fn(m) msg(m, False))
  Model(structs, enums, aliases, msgs)

fun find-struct(m: model, n: string): maybe<mstruct>
  m.structs.find(fn(s) s.name == n)

// A structure's own properties after those it inherits (`extends` and `mixins`); a redeclared property replaces the inherited one.
fun flat-props(m: model, s: mstruct): div list<prop>
  val inherited = s.supers.flatmap fn(n)
    match m.find-struct(n) { Just(p) -> flat-props(m, p); Nothing -> [] }
  val own = s.props.map(fn(p) p.name)
  inherited.filter(fn(p) !own.any(fn(o) o == p.name)).nub-by-name ++ s.props

fun nub-by-name(ps: list<prop>): list<prop>
  match ps
    Nil -> Nil
    Cons(p, rest) -> Cons(p, rest.filter(fn(q) q.name != p.name).pretend-decreasing.nub-by-name)

//----------------------------------------------------------------------
// Koka-side types
//----------------------------------------------------------------------

type kty
  KInt
  KFloat
  KString
  KBool
  KNull
  KAny
  KNamed(name: string)
  KAlias(name: string, inner: kty)
  KList(elem: kty)
  KMap(value: kty)
  KTuple(items: list<kty>)
  KMaybe(inner: kty)
  KStrLit(s: string)
  KIntLit(i: int)
  KBoolLit(b: bool)

struct kprop
  name: string
  typ: kty
  optional: bool
  documentation: string

type entity
  EStruct(name: string, props: list<kprop>, documentation: string)
  EUnion(name: string, alts: list<kty>, documentation: string)
  EEnum(name: string, is-string: bool, values: list<(string, json, string)>, custom: bool, documentation: string)
  EAlias(name: string, target: kty, documentation: string)

effect reg
  fun register(e: entity): ()

fun is-literal(k: kty): bool
  match k
    KStrLit -> True
    KIntLit -> True
    KBoolLit -> True
    _ -> False

fun lower(m: model, t: mtype, cx: string): <reg,div> kty
  match t
    MBase(n) -> match n
      "integer" -> KInt
      "uinteger" -> KInt
      "decimal" -> KFloat
      "boolean" -> KBool
      "null" -> KNull
      _ -> KString
    MRef(n) -> lower-ref(m, n)
    MArr(e) -> KList(lower(m, e, cx))
    MMap(v) -> KMap(lower(m, v, cx))
    MAnd -> KAny
    MTuple(ts) -> KTuple(ts.map(fn(x) lower(m, x, cx)))
    MLit(ps) ->
      lower-struct(m, cx, ps, "")
      KNamed(cx)
    MStrLit(s) -> KStrLit(s)
    MIntLit(i) -> KIntLit(i)
    MBoolLit(b) -> KBoolLit(b)
    MOr(ts) -> lower-or(m, ts, cx, False, "")

fun is-null(t: mtype): bool
  match t { MBase("null") -> True; _ -> False }

// A union is named after its type alias, or after the field or message it appears in (`hover.contents`); `short-names` shortens such context names.
fun lower-or(m: model, ts: list<mtype>, cx: string, is-named: bool, doc: string): <reg,div> kty
  val alts = ts.filter(fn(t) !t.is-null)
  val nullable = alts.length < ts.length
  val inner = match alts
    [x] -> lower(m, x, cx)
    _ ->
      val ks = alts.map fn(a)
        match a
          MLit(ps) ->
            val req = ps.filter(fn(p) !p.optional)
            val picked = (if req.is-nil then ps else req).take(2).map(fn(p) p.name.kebab)
            lower(m, a, cx ++ "." ++ (if picked.is-nil then "object" else picked.join("-")))
          _ -> lower(m, a, cx)
      val name = cx
      register(EUnion(name, ks, doc))
      KNamed(name)
  if nullable then KMaybe(inner) else inner

fun lower-struct(m: model, sname: string, ps: list<prop>, doc: string): <reg,div> ()
  val kps = ps.map(fn(p) Kprop(p.name, lower(m, p.typ, sname ++ "." ++ p.name.kebab), p.optional, p.documentation))
  register(EStruct(sname, kps, doc))

fun lower-ref(m: model, n: string): <reg,div> kty
  match n
    "LSPAny" -> KAny
    "LSPObject" -> KMap(KAny)
    "LSPArray" -> KList(KAny)
    _ ->
      if m.structs.any(fn(s) s.name == n) || m.enums.any(fn(e) e.name == n) then KNamed(n.kebab)
      else match m.aliases.find(fn(a) a.name == n)
        Just(a) -> lower-alias(m, a)
        Nothing -> KAny   // a proposed type that was left out

fun lower-alias(m: model, a: malias): <reg,div> kty
  val name = a.name.kebab
  match a.typ
    MOr(ts) | ts.filter(fn(t) !t.is-null).length > 1 ->
      lower-or(m, ts, name, True, a.documentation)
    t ->
      val k = lower(m, t, name)
      register(EAlias(name, k, a.documentation))
      KAlias(name, k)

fun alt-name(k: kty)
  match k
    KInt -> "int"
    KFloat -> "float"
    KString -> "string"
    KBool -> "bool"
    KNull -> "null"
    KAny -> "any"
    KNamed(n) -> n
    KAlias(n) -> n
    KList(e) -> e.alt-name ++ "-list"
    KMap -> "map"
    KTuple -> "tuple"
    KMaybe(e) -> e.alt-name
    KStrLit(s) -> s.kebab
    KIntLit(i) -> "n" ++ i.show
    KBoolLit(b) -> if b then "true" else "false"

fun kdeps(k: kty): div list<string>
  match k
    KNamed(n) -> [n]
    KAlias(n, t) -> Cons(n, t.kdeps)
    KList(t) -> t.kdeps
    KMap(t) -> t.kdeps
    KMaybe(t) -> t.kdeps
    KTuple(ts) -> ts.flatmap(kdeps)
    _ -> []

fun entity/deps(e: entity): div list<string>
  match e
    EStruct(_, ps) -> ps.flatmap(fn(p) p.typ.kdeps)
    EUnion(_, alts) -> alts.flatmap(kdeps)
    EAlias(_, t) -> t.kdeps
    EEnum -> []

//----------------------------------------------------------------------
// names
//----------------------------------------------------------------------

fun kebab(s: string): string
  val cs = s.list.map(fn(c) if c == '_' then '-' else c)
  val prevs = Cons(' ', cs)
  val nexts = cs.drop(1) ++ [' ']
  val parts = zipwith(zip(prevs, cs), nexts) fn((prev, c), next)
    if !c.is-upper then c.string
    else
      val dash = prev != ' ' && (prev.is-lower || prev.is-digit || (prev.is-upper && next.is-lower))
      (if dash then "-" else "") ++ c.ascii-lower.string
  parts.join.trim-left-dashes

fun ascii-lower(c: char): char
  if c >= 'A' && c <= 'Z' then (c.int + 32).char else c

fun ascii-upper(c: char): char
  if c >= 'a' && c <= 'z' then (c.int - 32).char else c

fun trim-left-dashes(s: string): string
  match s.list
    Cons('-', rest) -> rest.string.pretend-decreasing.trim-left-dashes
    _ -> s

// Words a generated name may not be. `recursive` is no Koka keyword, but Koka 3.2.9 writes a parameter named `recursive` bare into an inline section of a `.kki` interface,
// whose parser then reads it as the `recursive` marker of a definition and rejects the file, so a module that imports one fails to build warm.
val keywords = ["recursive", "type", "alias", "struct", "effect", "handler", "fun", "fn", "val", "var", "if", "then", "else", "elif",
                "match", "return", "with", "import", "module", "pub", "abstract", "extern", "inline", "noinline", "ctl",
                "final", "raw", "mask", "override", "named", "scoped", "linear", "rec", "co", "con", "in", "infix",
                "infixl", "infixr", "forall", "exists", "some", "open", "extend", "interface", "value", "reference",
                "unsafe", "behind", "include", "as", "context", "ctx", "lazy", "tail", "fip", "fbip", "div", "heap", "ref", "local"]

fun ident(s: string): string
  val k = s.kebab
  if keywords.any(fn(w) w == k) then k ++ "'" else k

fun strip-prefix(s: string, pre: string): string
  if s.starts-with(pre).bool && s.count > pre.count then s.list.drop(pre.count).string else s

// The module under `lsp/protocol/basic` that a shared type belongs to.
fun basic-group(n: string): string
  val has = fn(x) n.contains(x)
  val pre = fn(x) n.starts-with(x).bool
  if has("diagnostic") || n == "code-description" then "diagnostic"
  elif pre("notebook-") then "notebook"
  elif n.ends-with("-kind").bool || n.ends-with("-tag").bool || n == "insert-text-mode" then "kind"
  elif has("edit") || pre("create-file") || pre("rename-file") || pre("delete-file") || n == "change-annotation" then "edit"
  elif has("text-document") || pre("document-filter") || ["position", "range", "location"].any(fn(x) x == n) then "text-document"
  else "general"

// Writes the shared types as one module per group, and `basic` as the module that re-exports them all.
// A group imports the groups its types refer to; the groups must not import each other in a cycle.
// A type the meta model leaves unnamed is grouped with the named type it appears in, the first segment of its context (`origin`).
fun write-basic(mine: list<entity>, ents: list<entity>, origin: string -> string): <io,reg> ()
  val group = fn(n: string) n.origin.basic-group
  val groups = mine.map(fn(e) e.name.group).nub-str
  val group-of = fn(n: string) mine.find(fn(e) e.name == n).map(fn(e) e.name.group)
  val imports = groups.map fn(g)
    (g, mine.filter(fn(e) e.name.group == g).flatmap(deps).flatmap(fn(d) group-of(d).list).filter(fn(h) h != g).nub-str)
  fun cyclic(g: string, path: list<string>): div bool
    if path.any(fn(p) p == g) then True
    else imports.lookup(fn(x) x == g).default([]).any(fn(h) cyclic(h, Cons(g, path)))
  match groups.filter(fn(g) cyclic(g, []))
    Cons(g, _) -> throw("generate: the basic groups import each other in a cycle through " ++ g)
    Nil -> ()
  groups.foreach fn(g)
    write-pair("basic/" ++ g, imports.lookup(fn(x) x == g).default([]).map(fn(h) "basic/" ++ h), mine.filter(fn(e) e.name.group == g), [], ents)
  write-module("lsp/protocol/basic.kk",
    header ++ ["", "// The types that several areas share, grouped by topic.", "module lsp/protocol/basic", ""] ++
    groups.map(fn(g) "pub import lsp/protocol/basic/" ++ g))
  write-module("lsp/protocol/types/basic.kk",
    header ++ ["", "module lsp/protocol/types/basic", ""] ++
    groups.map(fn(g) "pub import lsp/protocol/types/basic/" ++ g))

// Writes module `lsp/protocol/<name>` and the module of its types, `lsp/protocol/types/<name>`, which it re-exports; `deps` names the modules it refers to.
// Koka 3.2.9 can fail to find a lazy type's generated `lazy-force` ("identifier ...lazy-force cannot be found") when functions matching it share its module,
// so the types module holds the declarations and enumeration codecs, which match no lazy type, and every `encode` lives in the public module.
fun write-pair(name: string, deps: list<string>, es: list<entity>, msgs: list<string>, ents: list<entity>): <io> ()
  val parts = es.map(fn(e) e.entity-parts(ents))
  write-module("lsp/protocol/types/" ++ name ++ ".kk",
    header ++ ["", "// The types of `lsp/protocol/" ++ name ++ "`, which re-exports them.", "module lsp/protocol/types/" ++ name, "",
               "pub import lsp/t-json", "pub import std/num/float64"] ++
    deps.map(fn(d) "pub import lsp/protocol/types/" ++ d) ++
    ["import lsp/internal/codec", "import lsp/protocol/internal/validate", ""] ++
    parts.flatmap(fn(pt) if pt.fst.is-nil then [] else pt.fst ++ [""]))
  write-module("lsp/protocol/" ++ name ++ ".kk",
    header ++ ["", "module lsp/protocol/" ++ name, "",
               "pub import lsp/protocol/types/" ++ name, "pub import lsp/t-json", "pub import std/num/float64", "pub import lsp/message"] ++
    deps.map(fn(d) "pub import lsp/protocol/" ++ d) ++
    ["import std/core/undiv", "import lsp/internal/codec", "import lsp/protocol/internal/validate", ""] ++
    parts.flatmap(fn(pt) if pt.snd.is-nil then [] else pt.snd ++ [""]) ++ msgs)

// An entity's code for its types module, and for its public module.
fun entity-parts(e: entity, ents: list<entity>): div (list<string>, list<string>)
  val is-encode = fn(l: string) l.starts-with("pub fun ").bool && l.contains("/encode(")
  match e
    EStruct(n, ps, doc) -> { val ls = emit-struct(n, ps, doc, ents); (ls.take-while(fn(l) !l.is-encode), ls.drop-while(fn(l) !l.is-encode)) }
    EUnion(n, alts, doc) -> { val ls = emit-union(n, alts, doc, ents); (ls.take-while(fn(l) !l.is-encode), ls.drop-while(fn(l) !l.is-encode)) }
    EEnum(n, str, vals, _, doc) -> (emit-enum(n, str, vals, doc), [])
    EAlias -> (e.emit-type, [])

// A constructor name: `hover-contents-markup-content` becomes `HoverContentsMarkupContent`.
fun pascal(s: string): string
  s.split("-").map(upper-first).join

fun upper-first(s: string): string
  match s.list
    Cons(c, rest) -> Cons(c.ascii-upper, rest).string
    Nil -> s

fun method-name(method: string): string
  method.split("/").filter(fn(seg) seg != "$").map(kebab).join("-")

// One line of documentation: the first paragraph, with `{@link X}` reduced to `X`.
fun doc-line(doc: string): string
  val para = doc.split("\n\n").head.default("").split("\n").map(trim).join(" ")
  para.replace-all("{@link ", "").replace-all("}", "").replace-all("{", "")

fun doc-lines(doc: string, indent: string = ""): list<string>
  val d = doc.doc-line
  if d.is-empty then [] else [indent ++ "// " ++ d]

//----------------------------------------------------------------------
// feature areas
//----------------------------------------------------------------------

val lifecycle-methods = ["initialize", "initialized", "shutdown", "exit", "client/registerCapability", "client/unregisterCapability",
                         "$/setTrace", "$/logTrace", "$/cancelRequest", "$/progress", "window/workDoneProgress/create",
                         "window/workDoneProgress/cancel", "telemetry/event"]

fun msg-area(method: string): string
  val segs = method.split("/")
  val sync = ["didOpen", "didChange", "didClose", "didSave", "willSave", "willSaveWaitUntil"]
  if lifecycle-methods.any(fn(x) x == method) then "lifecycle"
  else match segs
    Cons("window", _) -> "window"
    Cons("notebookDocument", _) -> "notebook-sync"
    Cons("textDocument", Cons(s, _)) | sync.any(fn(x) x == s) -> "text-sync"
    Cons(_, Cons("diagnostic", _)) -> "diagnostics"
    Cons("textDocument", Cons("publishDiagnostics", _)) -> "diagnostics"
    Cons("workspace", Cons(s, _)) | ["willCreateFiles", "didCreateFiles", "willRenameFiles", "didRenameFiles", "willDeleteFiles", "didDeleteFiles"].any(fn(x) x == s) -> "file-operations"
    Cons("workspace", Cons(s, _)) | s == "workspaceFolders" || s == "didChangeWorkspaceFolders" -> "workspace-folders"
    Cons("workspace", Cons(s, _)) | s == "configuration" || s == "didChangeConfiguration" -> "configuration"
    Cons("workspace", Cons("symbol", _)) -> "workspace-symbol"
    Cons("workspace", Cons("didChangeWatchedFiles", _)) -> "watched-files"
    Cons("workspace", Cons(s, _)) -> s.feature
    Cons("textDocument", Cons(s, _)) -> s.feature
    Cons(s, _) -> s.feature
    Nil -> "lifecycle"

fun feature(word: string): string
  val w = if word.starts-with("prepare").bool then word.list.drop(7).string else word
  val w2 = if w.ends-with("Item").bool then w.list.take(w.count - 4).string else w
  match w2.kebab
    "formatting" -> "formatting"
    "range-formatting" -> "formatting"
    "ranges-formatting" -> "formatting"
    "on-type-formatting" -> "formatting"
    "document-color" -> "color"
    "color-presentation" -> "color"
    "definition" -> "navigation"
    "declaration" -> "navigation"
    "type-definition" -> "navigation"
    "implementation" -> "navigation"
    "references" -> "navigation"
    k -> k

//----------------------------------------------------------------------
// expressions
//----------------------------------------------------------------------

fun kt(k: kty)
  match k
    KInt -> "int"
    KFloat -> "float64"
    KString -> "string"
    KBool -> "bool"
    KNull -> "()"
    KAny -> "lsp-any"
    KNamed(n) -> n
    KAlias(n) -> n
    KList(t) -> "list<" ++ t.kt ++ ">"
    KMap(t) -> "list<(string, " ++ t.kt ++ ")>"
    KTuple(ts) -> "(" ++ ts.map(kt).join(", ") ++ ")"
    KMaybe(t) -> "maybe<" ++ t.kt ++ ">"
    KStrLit -> "string"
    KIntLit -> "int"
    KBoolLit -> "bool"

fun v(d: int): string
  "x" ++ d.show

fun valid-fn(k: kty, d: int)
  "fn(" ++ v(d) ++ ") " ++ valid(k, v(d), d + 1)

fun valid(k: kty, x: string, d: int)
  "conforms(" ++ x ++ ", " ++ shape(k, fn(n) "shape-" ++ n) ++ ")"

// The shape of a type; `ref` spells a reference to a named protocol type.
fun shape(k: kty, ref: string -> string)
  match k
    KInt -> "SInt"
    KFloat -> "SNum"
    KString -> "SString"
    KBool -> "SBool"
    KNull -> "SNull"
    KAny -> "SAny"
    KNamed(n) -> ref(n)
    KAlias(_, t) -> shape(t, ref)
    KList(t) -> "SList(" ++ shape(t, ref) ++ ")"
    KMap(t) -> "SMap(" ++ shape(t, ref) ++ ")"
    KTuple(ts) -> "STuple([" ++ ts.map(fn(t) shape(t, ref)).join(", ") ++ "])"
    KMaybe(t) -> "SNullable(" ++ shape(t, ref) ++ ")"
    KStrLit(str) -> "SStr(" ++ str.show ++ ")"
    KIntLit(i) -> "SIntV(" ++ i.show ++ ")"
    KBoolLit(b) -> "SBoolV(" ++ (if b then "True" else "False") ++ ")"

// What kind of entity a name is: decoding and encoding differ for lazy types (structures, unions) and enumerations.
fun is-enum(n: string, ents: list<entity>): bool
  match ents.find(fn(e) e.name == n) { Just(EEnum) -> True; _ -> False }

// Decodes JSON `x` as type `k`; total, so a lazy body can call it.
fun dec(k: kty, x: string, d: int, ents: list<entity>): div string
  match k
    KInt -> "j-int(" ++ x ++ ")"
    KFloat -> "j-num(" ++ x ++ ")"
    KString -> "j-string(" ++ x ++ ")"
    KBool -> "j-bool(" ++ x ++ ")"
    KNull -> "()"
    KAny -> "unsafe/t-json(" ++ x ++ ")"
    KNamed(n) -> if n.is-enum(ents) then n ++ "/decode(unsafe/wire(" ++ x ++ "))" else n.pascal ++ "Wire(unsafe/wire(" ++ x ++ "))"
    KAlias(_, t) -> dec(t, x, d, ents)
    KList(t) -> "j-list(" ++ x ++ ").list/map(fn(" ++ v(d) ++ ") " ++ dec(t, v(d), d + 1, ents) ++ ")"
    KMap(t) -> "j-fields(" ++ x ++ ").list/map(fn((k" ++ d.show ++ ", " ++ v(d) ++ ")) (k" ++ d.show ++ ", " ++ dec(t, v(d), d + 1, ents) ++ "))"
    KTuple(ts) -> "(" ++ ts.map-indexed(fn(i, t) dec(t, "j-at(" ++ x ++ ", " ++ i.show ++ ")", d, ents)).join(", ") ++ ")"
    KMaybe(t) -> "(if j-is-null(" ++ x ++ ") then Nothing else Just(" ++ dec(t, x, d, ents) ++ "))"
    KStrLit -> "j-string(" ++ x ++ ")"
    KIntLit -> "j-int(" ++ x ++ ")"
    KBoolLit -> "j-bool(" ++ x ++ ")"

// Encodes `x` of type `k` as JSON.
fun enc(k: kty, x: string, d: int, ents: list<entity>): div string
  match k
    KInt -> "JSInt(" ++ x ++ ")"
    KFloat -> "JSNum(" ++ x ++ ")"
    KString -> "JSString(" ++ x ++ ")"
    KBool -> "JSBool(" ++ x ++ ")"
    KNull -> "JSNull"
    KAny -> "unsafe/json(" ++ x ++ ")"
    KNamed(n) -> "unsafe/wire-json(" ++ n ++ "/encode(" ++ x ++ "))"
    KAlias(_, t) -> enc(t, x, d, ents)
    KList(t) -> "JSList(" ++ x ++ ".list/map(fn(" ++ v(d) ++ ") " ++ enc(t, v(d), d + 1, ents) ++ "))"
    KMap(t) -> "JSObj(" ++ x ++ ".list/map(fn((k" ++ d.show ++ ", " ++ v(d) ++ ")) (k" ++ d.show ++ ", " ++ enc(t, v(d), d + 1, ents) ++ ")))"
    KTuple(ts) ->
      val vs = ts.map-indexed(fn(i, _) v(d) ++ "_" ++ i.show)
      "(match " ++ x ++ " { (" ++ vs.join(", ") ++ ") -> JSList([" ++ zipwith(ts, vs, fn(t, y) enc(t, y, d + 1, ents)).join(", ") ++ "]) })"
    KMaybe(t) -> "(match " ++ x ++ " { Just(" ++ v(d) ++ ") -> " ++ enc(t, v(d), d + 1, ents) ++ "; Nothing -> JSNull })"
    KStrLit(str) -> "JSString(" ++ str.show ++ ")"
    KIntLit(i) -> "JSInt(" ++ i.show ++ ")"
    KBoolLit(b) -> "JSBool(" ++ (if b then "True" else "False") ++ ")"

// Encodes `x` of type `k` as a `wire`; a named type's `encode` already gives one.
fun enc-wire(k: kty, x: string, ents: list<entity>): div string
  match k
    KNamed(n) -> n ++ "/encode(" ++ x ++ ")"
    KAlias(_, t) -> enc-wire(t, x, ents)
    _ -> "unsafe/wire(" ++ enc(k, x, 0, ents) ++ ")"

// The machine words a constructor field of type `k` takes: `maybe` and tuples are unboxed.
// A lazy constructor is padded to the size of its result, so that a match overwrites it in place instead of allocating an indirection.
fun words(k: kty): div int
  match k
    KMaybe(t) -> 1 + t.words
    KTuple(ts) -> ts.foldl(0, fn(n, t) n + t.words)
    KAlias(_, t) -> t.words
    _ -> 1

fun strip-maybe(k: kty): kty
  match k { KMaybe(t) -> t; _ -> k }

//----------------------------------------------------------------------
// emission
//----------------------------------------------------------------------

val header = ["/*----------------------------------------------------------------------------",
              "   Copyright 2026, Koka-Community Authors",
              "",
              "   Licensed under the MIT License (\"The License\"). You may not",
              "   use this file except in compliance with the License. A copy of the License",
              "   can be found in the LICENSE file at the root of this distribution.",
              "----------------------------------------------------------------------------*/",
              "",
              "// GENERATED by tools/generate.kk from spec/metaModel.json: do not edit."]

fun emit-type(e: entity)
  match e
    EAlias(n, t, doc) -> doc-lines(doc) ++ ["pub alias " ++ n ++ " = " ++ t.kt]
    _ -> []

fun entity-shape(e: entity, ref: string -> string)
  match e
    EStruct(_, ps) -> "SObj([" ++ ps.filter(fn(p) !p.optional).map(fn(p) "(" ++ p.name.show ++ ", " ++ shape(p.typ, ref) ++ ")").join(", ") ++ "])"
    EUnion(_, alts) -> "SOr([" ++ alts.map(fn(k) shape(k, ref)).join(", ") ++ "])"
    EEnum(_, is-string, vals, custom) ->
      val lits = if custom then [] else vals.map(fn((_, x, _)) match x { JSString(str) -> "JSString(" ++ str.show ++ ")"; JSInt(i) -> "JSInt(" ++ i.show ++ ")"; _ -> "JSNull" })
      "SEnum(" ++ (if is-string then "True" else "False") ++ ", [" ++ lits.join(", ") ++ "])"
    EAlias(_, t) -> shape(t, ref)

// A structure is a lazy type: its constructor builds a value, and its `Wire` constructor holds received JSON until a match decodes it.
// Required fields come first; optional fields are `maybe` parameters defaulting to `Nothing`; literal fields are fixed and not parameters.
fun emit-struct(n: string, ps: list<kprop>, doc: string, ents: list<entity>): div list<string>
  val req = ps.filter(fn(p) !p.optional && !p.typ.is-literal)
  val opt = ps.filter(fn(p) p.optional)
  val params = req ++ opt
  val cn = n.pascal
  val ftype = fn(p: kprop) if p.optional then "maybe<" ++ p.typ.strip-maybe.kt ++ ">" else p.typ.kt
  val fields = params.map(fn(p) p.name.ident ++ ": " ++ p.ftype ++ (if p.optional then " = Nothing" else ""))
  val nwords = params.foldl(0, fn(acc, p) acc + (if p.optional then 1 + p.typ.strip-maybe.words else p.typ.words))
  val pads = list(1, nwords - 1).map(fn(i) ", pad" ++ i.show ++ ": pad = Pad")
  val decs = params.map fn(p)
    if p.optional then "j-opt(j, " ++ p.name.show ++ ", fn(_) True, fn(y) " ++ dec(p.typ.strip-maybe, "y", 0, ents) ++ ")"
    else dec(p.typ, "j-req(j, " ++ p.name.show ++ ")", 0, ents)
  val app = fn(args: list<string>) if args.is-nil then cn else cn ++ "(" ++ args.join(", ") ++ ")"
  val vars = params.map-indexed(fn(i, _) "f" ++ i.show)
  val var-of = fn(p: kprop) params.map-indexed(fn(i, q) (q.name, "f" ++ i.show)).lookup(fn(x) x == p.name).default("")
  val out = ps.map fn(p)
    if p.optional then p.var-of ++ ".maybe/map(fn(y) (" ++ p.name.show ++ ", " ++ enc(p.typ.strip-maybe, "y", 0, ents) ++ "))"
    elif p.typ.is-literal then "Just((" ++ p.name.show ++ ", " ++ enc(p.typ, "", 0, ents) ++ "))"
    else "Just((" ++ p.name.show ++ ", " ++ enc(p.typ, p.var-of, 0, ents) ++ "))"
  doc-lines(doc) ++
  ["pub lazy type " ++ n] ++
  ["  pub " ++ app(fields),
   "  lazy " ++ cn ++ "Wire(wire: wire" ++ pads.join ++ ") ->",
   "    val j = unsafe/wire-json(wire)",
   "    " ++ app(decs), "",
   "pub fun " ++ n ++ "/encode(x: " ++ n ++ "): div wire",
   "  lazy match x",
   "    " ++ cn ++ "Wire(w) -> w",
   "    _ -> match x",
   "      " ++ app(vars) ++ " -> unsafe/wire(j-obj([" ++ out.join(", ") ++ "]))"]

// A structure alternative that requires more fields, or fixes a literal field, is tested first:
// a value that has the fields of the more specific alternative also has those of the less specific one.
fun specificity(k: kty, ents: list<entity>)
  match k
    KNamed(n) -> match ents.find(fn(e) e.name == n)
      Just(EStruct(_, ps)) -> ps.filter(fn(p) !p.optional).length + 10 * ps.filter(fn(p) !p.optional && p.typ.is-literal).length
      _ -> 0
    _ -> 0

fun by-specificity(x: (int, kty), y: (int, kty), ents: list<entity>): div order
  val sa = specificity(x.snd, ents)
  val sb = specificity(y.snd, ents)
  if sa == sb then cmp(x.fst, y.fst) else cmp(sb, sa)

// A union is a lazy type with one constructor per alternative, and `Unknown` for an alternative this model lacks (a newer protocol version's).
// Its `Wire` constructor tells the alternatives apart when matched, most specific first, by their top two levels.
fun emit-union(n: string, alts0: list<kty>, doc: string, ents: list<entity>): div list<string>
  val alts = alts0.map-indexed(fn(i, k) (i, k)).isort(fn(x, y) by-specificity(x, y, ents)).map(snd)
  val labels = alts.map(fn(k) k.alt-name.strip-prefix(n ++ "-")).distinct-labels
  val names = labels.map-indexed fn(i, a)
    if labels.take(i).any(fn(o) o == a) then a ++ "-n" ++ i.show else a
  val cname = fn(a) n ++ "/" ++ a.pascal
  val unknown = n ++ "/Unknown"
  val tests = zipwith(alts, names, fn(k, a) (k, a)).map-indexed fn(i, (k, a))
    (if i == 0 then "    if " else "    elif ") ++ "conforms-shallow(j, " ++ shape(k, fn(r) "shape-" ++ r) ++ ") then " ++ cname(a) ++ "(" ++ dec(k, "j", 0, ents) ++ ")"
  doc-lines(doc) ++
  ["pub lazy type " ++ n] ++
  zipwith(alts, names, fn(k, a) "  pub " ++ cname(a) ++ "(" ++ a.ident ++ ": " ++ k.kt ++ ")") ++
  ["  pub " ++ unknown ++ "(unknown: lsp-any)",
   "  lazy " ++ n.pascal ++ "Wire(wire: wire) ->",
   "    val j = unsafe/wire-json(wire)"] ++ tests ++
  ["    else " ++ unknown ++ "(unsafe/t-json(j))", "",
   "pub fun " ++ n ++ "/encode(x: " ++ n ++ "): div wire",
   "  lazy match x",
   "    " ++ n.pascal ++ "Wire(w) -> w",
   "    _ -> match x"] ++
  zipwith(alts, names, fn(k, a) "      " ++ cname(a) ++ "(y) -> " ++ enc-wire(k, "y", ents)) ++
  ["      " ++ unknown ++ "(y) -> unsafe/wire(unsafe/json(y))"]

// An enumeration is an ordinary datatype with one constructor per value, and `Other` for a value this model lacks (a custom value, or a newer protocol version's).
fun emit-enum(n: string, is-string: bool, vals: list<(string, json, string)>, doc: string): list<string>
  val cname = fn(a) n ++ "/" ++ a.kebab.pascal
  val other = n ++ "/Other"
  val otype = if is-string then "string" else "int"
  val lit = fn(x: json) match x { JSString(s) -> "JSString(" ++ s.show ++ ")"; JSInt(i) -> "JSInt(" ++ i.show ++ ")"; _ -> "JSNull" }
  doc-lines(doc) ++
  ["pub type " ++ n] ++
  vals.flatmap(fn((a, _, d)) doc-lines(d, "  ") ++ ["  " ++ cname(a)]) ++
  ["  " ++ other ++ "(value: " ++ otype ++ ")", "",
   "pub fun " ++ n ++ "/decode(w: wire): " ++ n,
   "  match unsafe/wire-json(w)"] ++
  vals.map(fn((a, x, _)) "    " ++ lit(x) ++ " -> " ++ cname(a)) ++
  ["    j -> " ++ other ++ "(" ++ (if is-string then "j-string(j)" else "j-int(j)") ++ ")", "",
   "pub fun " ++ n ++ "/encode(x: " ++ n ++ "): wire",
   "  val j = match x"] ++
  vals.map(fn((a, x, _)) "    " ++ cname(a) ++ " -> " ++ lit(x)) ++
  ["    " ++ other ++ "(v) -> " ++ (if is-string then "JSString(v)" else "JSInt(v)"),
   "  unsafe/wire(j)"]

// A message's encoders are total: an `encode` is `div` only because a match on a lazy type is, and it terminates on the finite value it encodes.
fun emit-msg(msg: mmsg, p: maybe<kty>, res: maybe<kty>, taken: list<string>, ents: list<entity>): div list<string>
  val base = msg.method.method-name
  val name = if taken.any(fn(t) t == base) then base ++ (if msg.is-request then "-request" else "-notification") else base
  val ptype = p.map(kt).default("()")
  val pdec = match p
    Just(k) -> "fn(j) if " ++ valid(k, "j", 0) ++ " then Just(" ++ dec(k, "j", 0, ents) ++ ") else Nothing"
    Nothing -> "fn(_) Just(())"
  val penc = match p
    Just(k) -> "fn(x) pretend-no-div(fn() " ++ enc(k, "x", 0, ents) ++ ")"
    Nothing -> "fn(_) JSNull"
  if msg.is-request then
    val r = res.default(KNull)
    doc-lines(msg.documentation) ++
    ["pub val " ++ name ++ " : request<" ++ ptype ++ ", " ++ r.kt ++ "> =",
     "  unsafe/request(" ++ msg.method.show ++ ",",
     "    " ++ pdec ++ ",", "    " ++ penc ++ ",",
     "    fn(j) if " ++ valid(r, "j", 0) ++ " then Just(" ++ dec(r, "j", 0, ents) ++ ") else Nothing,",
     "    fn(x) pretend-no-div(fn() " ++ enc(r, "x", 0, ents) ++ "))", ""]
  else
    doc-lines(msg.documentation) ++
    ["pub val " ++ name ++ " : notification<" ++ ptype ++ "> =",
     "  unsafe/notification(" ++ msg.method.show ++ ",", "    " ++ pdec ++ ",", "    " ++ penc ++ ")", ""]

//----------------------------------------------------------------------
// main
//----------------------------------------------------------------------

fun collect(action: () -> <reg,div|e> a): <div|e> (a, list<entity>)
  var ents := []
  val h = handler
    fun register(e: entity)
      if !ents.any(fn(o: entity) o.name == e.name) then ents := Cons(e, ents)
  val x = h(action)
  (x, ents.reverse)

// A type the meta model leaves unnamed is named after its context, one `.`-separated segment per enclosing type, field or literal: `server-capabilities.hover-provider`.
// It gets the shortest tail of its context that is no other type's name, so it reads `hover-provider`, and importing several areas together never brings two types of one name.
// Before taking a whole enclosing type's name, a tail tries it without its role (`publish-diagnostics-tag-support`, not `publish-diagnostics-client-capabilities-tag-support`).
fun short-names(names: list<string>): <div,exn> list<(string, string)>
  val fixed = names.filter(fn(n) !n.contains("."))
  fun cands(segs: list<string>): list<string>
    list(1, segs.length).flatmap fn(k)
      match segs.drop(segs.length - k)
        Cons(outer, inner) ->
          val full = Cons(outer, inner).join("-")
          val bare = outer.strip-role
          if k > 1 && bare != outer then [Cons(bare, inner).join("-"), full] else [full]
        Nil -> []
  fun go(ks: list<(string, list<string>, int)>): <div,exn> list<(string, string)>
    val cs = ks.map(fn((n, cl, k)) (n, cl, k, cl[k].default(n)))
    val bad = cs.map fn((n, cl, k, c))
      k + 1 < cl.length && (reserved-type-names.any(fn(r) r == c) || fixed.any(fn(f) f == c) || cs.any(fn((o, _, _, oc)) o != n && oc == c))
    if bad.all(fn(b) !b) then cs.map(fn((n, _, _, c)) (n, c))
    else go(zipwith(ks, bad, fn((n, segs, k), b) (n, segs, if b then k + 1 else k)))
  val result = go(names.filter(fn(n) n.contains(".")).map(fn(n) (n, n.split(".").cands, 0))) ++ fixed.map(fn(n) (n, n))
  match result.map(snd).filter(fn(c) result.filter(fn((_, d)) d == c).length > 1)
    Cons(c, _) -> throw("generate: two types are both named " ++ c)
    Nil -> result

// The meta model repeats some unnamed types: `NotebookDocumentSyncRegistrationOptions` copies the literals of `NotebookDocumentSyncOptions`.
// Unnamed types of the same structure are one type, named after the shortest of their contexts; the result maps each unnamed type to that one.
// Merging two types can make the types that refer to them the same, so this repeats until nothing merges.
fun merge-same(ents: list<entity>): div list<(string, string)>
  val synth = ents.filter(fn(e) e.name.contains("."))
  fun go(same: list<(string, string)>): div list<(string, string)>
    val canon = fn(n: string) same.lookup(fn(x) x == n).default(n)
    val sigs = synth.map(fn(e) (e.name, e.rename(canon).signature))
    val next = sigs.map fn((n, sg))
      val reps = sigs.filter(fn((_, o)) o == sg).map(fst).isort(fn(a, b) if a.count != b.count then cmp(a.count, b.count) else cmp(a, b))
      (n, reps.head.default(n))
    if zipwith(same, next, fn((_, a), (_, b)) a == b).all(fn(x) x) then same else go(next)
  go(synth.map(fn(e) (e.name, e.name)))

// An entity's structure without its name or documentation.
fun entity/signature(e: entity): div string
  match e
    EStruct(_, ps) -> "S{" ++ ps.map(fn(p) p.name ++ (if p.optional then "?:" else ":") ++ p.typ.signature).join(",") ++ "}"
    EUnion(_, alts) -> "U{" ++ alts.map(signature).join("|") ++ "}"
    EEnum(n) -> "E:" ++ n
    EAlias(_, t) -> "A:" ++ t.signature

fun kty/signature(k: kty): div string
  match k
    KInt -> "int"
    KFloat -> "float"
    KString -> "string"
    KBool -> "bool"
    KNull -> "null"
    KAny -> "any"
    KNamed(n) -> "#" ++ n
    KAlias(n, _) -> "#" ++ n
    KList(t) -> "[" ++ t.signature ++ "]"
    KMap(t) -> "{" ++ t.signature ++ "}"
    KTuple(ts) -> "(" ++ ts.map(signature).join(",") ++ ")"
    KMaybe(t) -> "?" ++ t.signature
    KStrLit(x) -> x.show
    KIntLit(i) -> i.show
    KBoolLit(b) -> b.show

// A type name without the word that says what role the type plays.
fun strip-role(s: string): string
  match ["-client-capabilities", "-server-capabilities", "-registration-options", "-options", "-capabilities", "-params"].filter(fn(r) s.ends-with(r).bool)
    Cons(r, _) -> s.list.take(s.count - r.count).string
    Nil -> s

// Union alternatives are labelled by what tells them apart: the words all of them start or end with are dropped (`full`, `unchanged`), unless that empties a label.
fun distinct-labels(ls: list<string>): div list<string>
  if ls.length < 2 then ls
  else
    val ws = ls.map(fn(l) l.split("-"))
    val pre = common-words(ws)
    val ws1 = if pre > 0 && ws.all(fn(w) w.length > pre) then ws.map(fn(w) w.drop(pre)) else ws
    val suf = common-words(ws1.map(reverse))
    val ws2 = if suf > 0 && ws1.all(fn(w) w.length > suf) then ws1.map(fn(w) w.take(w.length - suf)) else ws1
    ws2.map(fn(w) w.join("-"))

// The number of leading words all the lists share.
fun common-words(ws: list<list<string>>): div int
  match ws.map(fn(w) w.head)
    Cons(Just(x), rest) | rest.all(fn(y) y == Just(x)) -> 1 + common-words(ws.map(fn(w) w.drop(1)))
    _ -> 0

// Names a shortened type must not take: Koka keywords, std types, and words too generic to name a type alone.
val reserved-type-names = keywords ++ ["int", "string", "bool", "char", "list", "maybe", "either", "vector", "float64", "bytes", "json",
                                       "order", "exn", "io", "any", "null", "map", "tuple", "object", "params", "result", "options", "value", "kind"]

fun kty/rename(k: kty, f: string -> string): div kty
  match k
    KNamed(n) -> KNamed(f(n))
    KAlias(n, t) -> KAlias(f(n), t.rename(f))
    KList(t) -> KList(t.rename(f))
    KMap(t) -> KMap(t.rename(f))
    KMaybe(t) -> KMaybe(t.rename(f))
    KTuple(ts) -> KTuple(ts.map(fn(t) t.rename(f)))
    _ -> k

fun entity/rename(e: entity, f: string -> string): div entity
  match e
    EStruct(n, ps, d) -> EStruct(f(n), ps.map(fn(p) p(typ = p.typ.rename(f))), d)
    EUnion(n, alts, d) -> EUnion(f(n), alts.map(fn(t) t.rename(f)), d)
    EEnum(n, str, vals, custom, d) -> EEnum(f(n), str, vals, custom, d)
    EAlias(n, t, d) -> EAlias(f(n), t.rename(f), d)

// The types reachable from `roots`, not going into the types in `stop`.
fun reach(roots: list<string>, ents: list<entity>, stop: list<string>): div list<string>
  fun go(todo: list<string>, seen: list<string>): div list<string>
    match todo
      Nil -> seen
      Cons(n, rest) ->
        if seen.any(fn(s) s == n) || stop.any(fn(s) s == n) then go(rest, seen)
        else
          val ds = ents.find(fn(e) e.name == n).map(deps).default([])
          go(ds ++ rest, Cons(n, seen))
  go(roots, [])

fun write-module(file: string, lines: list<string>): <io> ()
  write-text-file(file.path, lines.join("\n") ++ "\n")

pub fun main()
  val m = read-text-file("spec/metaModel.json".path).parse.to-model
  // Lower every message first: the area of a type depends on which messages reach it.
  val ((msgk0, _), ents0) = collect
    val msgk = m.msgs.map fn(msg)
      val base = msg.method.method-name
      (msg, (msg.params.map(fn(t) lower(m, t, base ++ ".params")), msg.result.map(fn(t) lower(m, t, base ++ ".result"))))
    m.structs.foreach(fn(s) lower-struct(m, s.name.kebab, flat-props(m, s), s.documentation))
    m.enums.foreach(fn(e) register(EEnum(e.name.kebab, e.is-string, e.values, e.custom, e.documentation)))
    val _aliases = m.aliases.filter(fn(a) !["LSPAny", "LSPObject", "LSPArray"].any(fn(x) x == a.name)).map(fn(a) lower-alias(m, a))
    (msgk, ())
  val same = merge-same(ents0)
  val canon : string -> string = fn(n) same.lookup(fn(x) x == n).default(n)
  val kept = ents0.filter(fn(e) canon(e.name) == e.name)
  val short = short-names(kept.map(name))
  val rn : string -> string = fn(n) { val c = canon(n); short.lookup(fn(x) x == c).default(c) }
  val ents = kept.map(fn(e) e.rename(rn))
  val origin = fn(n: string) short.find(fn((_, c)) c == n).map(fn((o, _)) o.split(".").head.default(o)).default(n)
  val msgio = msgk0.map(fn((msg, (p, r))) (msg.method, (p.map(fn(k) k.rename(rn)), r.map(fn(k) k.rename(rn)))))
  val msgk = msgk0.map(fn((msg, _)) (msg, msgio.lookup(fn(x) x == msg.method).map(fn((p, r)) p.list ++ r.list).default([])))
  // The two capability structures are areas of their own, rooted at the structure, which `lifecycle` imports.
  // Most of the protocol's types are capabilities that only `initialize` uses, and neither half refers to the other, so the halves compile in parallel.
  val cap-areas = ["client-capabilities", "server-capabilities"]
  val areas = msgk.map(fn((msg, _)) msg.method.msg-area).nub-str ++ cap-areas
  val msg-roots = msgk.map(fn((msg, ks)) (msg.method.msg-area, ks.flatmap(kdeps))) ++ cap-areas.map(fn(c) (c, [c]))
  // A type belongs to the one area whose messages reach it, or to `basic` when several areas reach it.
  // A type that no message reaches is placed by the longest area name it starts with, and is a root of that area like a message's types.
  // Its dependencies are then reached by every area it is, so an area module refers only to its own types, to `basic`, and to the areas whose reach it stops at.
  fun reached-by(roots: list<(string, list<string>)>): div list<(string, list<string>)>
    areas.map(fn(a) (a, reach(roots.filter(fn((r, _)) r == a).flatmap(snd), ents, cap-areas.filter(fn(c) c != a))))
  val by-msg = reached-by(msg-roots)
  fun prefix-area(n: string): string
    match areas.filter(fn(a) n == a || n.starts-with(a ++ "-").bool).isort(fn(x, y) cmp(y.count, x.count))
      Cons(a, _) -> a
      Nil -> "lifecycle"
  val unreached = ents.map(name).filter(fn(n) !by-msg.any(fn((_, rs)) rs.any(fn(r) r == n)))
  val reached = reached-by(msg-roots ++ unreached.map(fn(n) (n.prefix-area, [n])))
  fun area-of(n: string): div string
    match reached.filter(fn((_, rs)) rs.any(fn(r) r == n)).map(fst).nub-str
      [a] -> a
      _ -> "basic"
  val placed = ents.map(fn(e) (e, area-of(e.name)))
  // The other areas an area's types and messages refer to; only the capability areas are ever referred to.
  val area-imports = areas.map fn(a)
    val refs = placed.filter(fn((_, x)) x == a).flatmap(fn((e, _)) e.deps) ++ msg-roots.filter(fn((r, _)) r == a).flatmap(snd)
    (a, refs.flatmap(fn(n) placed.find(fn((e, _)) e.name == n).map(snd).list).filter(fn(x) x != a && x != "basic").nub-str)
  fun area-cyclic(a: string, path: list<string>): div bool
    if path.any(fn(p) p == a) then True
    else area-imports.lookup(fn(x) x == a).default([]).any(fn(b) area-cyclic(b, Cons(a, path)))
  match areas.filter(fn(a) area-cyclic(a, []))
    Cons(a, _) -> throw("generate: areas import each other in a cycle through " ++ a)
    Nil -> ()
  val all-areas = Cons("basic", areas).nub-str
  val taken = ents.map(name) ++ ents.flatmap(fn(e) match e { EStruct(_, ps) -> ps.map(fn(p) p.name.ident); _ -> [] })

  ensure-dir("lsp/protocol/internal".path)
  ensure-dir("lsp/protocol/basic".path)
  ensure-dir("lsp/protocol/types/basic".path)
  val shaped = ents.filter(fn(e) match e { EAlias -> False; _ -> True })
  val index = shaped.map-indexed(fn(i, e) (e.name, i))
  val ref = fn(n: string) "SRef(" ++ index.lookup(fn(x) x == n).default(-1).show ++ ")"
  write-module("lsp/protocol/internal/validate.kk",
    header ++ ["", "// The shape of every protocol type: required fields present and of their declared shape.",
               "module lsp/protocol/internal/validate", "", "pub import lsp/internal/schema", "import lsp/internal/json", "",
               "pub fun conforms(j: json, s: shape): bool", "  schema/conforms(j, s, table)", "",
               "pub fun conforms-shallow(j: json, s: shape): bool", "  schema/conforms-shallow(j, s, table)", "",
               "// Each type's shape is a value of its own: as one vector literal, clang took 12.8 s on this module, and 4.9 s as one value per shape (debug build, Koka 3.2.9).",
               "val table : list<shape> = ["] ++
    shaped.map-indexed(fn(i, e) "  shape-" ++ e.name ++ (if i + 1 < shaped.length then "," else "")) ++
    ["]", ""] ++
    shaped.map-indexed(fn(i, e) "pub val shape-" ++ e.name ++ " : shape = " ++ entity-shape(e, ref) ++ "  // " ++ i.show))
  val (_, _) = collect
    all-areas.foreach fn(area)
      val mine = placed.filter(fn((_, a)) a == area).map(fst)
      val msgs = msgk.filter(fn((msg, _)) msg.method.msg-area == area).flatmap(fn((msg, _)) { val (p, r) = msgio.lookup(fn(x) x == msg.method).default((Nothing, Nothing)); emit-msg(msg, p, r, taken, ents) })
      if area == "basic" then write-basic(mine, ents, origin)
      else write-pair(area, Cons("basic", area-imports.lookup(fn(x) x == area).default([])), mine, msgs, ents)
    ()
  write-module("lsp/protocol.kk",
    header ++ ["", "// The whole protocol. Importing a single area module compiles less.", "module lsp/protocol", ""] ++
    all-areas.map(fn(a) "pub import lsp/protocol/" ++ a))
  println("generated " ++ ents.length.show ++ " types in " ++ all-areas.length.show ++ " area modules")

// A stable insertion sort: these lists have a handful of elements.
fun isort(xs: list<a>, c: (a, a) -> e order): e list<a>
  fun insert(x, ys)
    match ys
      Cons(y, rest) -> if c(y, x) != Gt then Cons(y, insert(x, rest)) else Cons(x, ys)
      Nil -> [x]
  xs.foldl([], fn(acc, x) insert(x, acc))

fun nub-str(xs: list<string>): list<string>
  match xs
    Nil -> Nil
    Cons(x, rest) -> Cons(x, rest.filter(fn(y) y != x).pretend-decreasing.nub-str)
