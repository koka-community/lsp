/*----------------------------------------------------------------------------
   Copyright 2026, Koka-Community Authors

   Licensed under the MIT License ("The License"). You may not
   use this file except in compliance with the License. A copy of the License
   can be found in the LICENSE file at the root of this distribution.
----------------------------------------------------------------------------*/

// The JSON values the protocol is carried in.
//
// This module is an implementation detail of the library: no public type or function outside `lsp/internal` mentions `json`.
// Users see typed values (`lsp/t-json`), so this representation can change without breaking them.
module lsp/internal/json

import std/num/float64
import std/core/undiv

pub type json
  JSNull
  JSBool(b: bool)
  JSInt(i: int)
  JSNum(d: float64)
  JSString(s: string)
  JSList(items: list<json>)
  JSObj(fields: list<(string, json)>)

// The value of field `key`, if `j` is an object that has it.
pub fun field(j: json, key: string): maybe<json>
  match j
    JSObj(fs) -> fs.lookup(fn(k) k == key)
    _ -> Nothing

pub fun json/(==)(a: json, b: json): bool
  with pretend-no-div
  eq(a, b)

fun eq(a: json, b: json): div bool
  match (a, b)
    (JSNull, JSNull) -> True
    (JSBool(x), JSBool(y)) -> x == y
    (JSInt(x), JSInt(y)) -> x == y
    (JSNum(x), JSNum(y)) -> x == y
    (JSString(x), JSString(y)) -> x == y
    (JSList(xs), JSList(ys)) -> xs.length == ys.length && zipwith(xs, ys, eq).all(id)
    // Field order is not significant in JSON objects.
    (JSObj(xs), JSObj(ys)) -> xs.length == ys.length && xs.all(fn((k, x)) match ys.lookup(fn(k2) k2 == k) { Just(y) -> eq(x, y); Nothing -> False })
    _ -> False

//----------------------------------------------------------------------
// printing
//----------------------------------------------------------------------

pub fun json/show(j: json): string
  with pretend-no-div
  j.render

fun render(j: json): div string
  match j
    JSNull -> "null"
    JSBool(b) -> if b then "true" else "false"
    JSInt(i) -> i.show
    JSNum(d) -> d.show
    JSString(s) -> s.quote
    JSList(xs) -> "[" ++ xs.map(render).join(",") ++ "]"
    JSObj(fs) -> "{" ++ fs.map(fn((k, v)) k.quote ++ ":" ++ v.render).join(",") ++ "}"

// RFC 8259 requires every character below 0x20 to be escaped inside a string.
fun quote(s: string): string
  "\"" ++ s.list.map(fn(c)
    match c
      '"' -> "\\\""
      '\\' -> "\\\\"
      '\n' -> "\\n"
      '\r' -> "\\r"
      '\t' -> "\\t"
      _ -> if c.int < 0x20 then "\\u" ++ c.int.show-hex(4, False, "") else c.string
  ).join ++ "\""

//----------------------------------------------------------------------
// parsing
//----------------------------------------------------------------------

pub fun parse(s: string): <exn,div> json
  val (j, rest) = s.list.ws.value
  match rest.ws
    Nil -> j
    cs -> fail("trailing input", cs)

alias input = list<char>

fun fail(msg: string, cs: input): exn a
  throw("json: " ++ msg ++ " at " ++ cs.take(24).string.show)

fun ws(cs: input): input
  match cs
    Cons(c, r) | c == ' ' || c == '\n' || c == '\r' || c == '\t' -> r.pretend-decreasing.ws
    _ -> cs

fun value(cs: input): <exn,div> (json, input)
  match cs
    Cons('{', r) -> r.ws.members([])
    Cons('[', r) -> r.ws.elements([])
    Cons('"', r) ->
      val (s, r2) = r.str([])
      (JSString(s), r2)
    Cons('t', Cons('r', Cons('u', Cons('e', r)))) -> (JSBool(True), r)
    Cons('f', Cons('a', Cons('l', Cons('s', Cons('e', r))))) -> (JSBool(False), r)
    Cons('n', Cons('u', Cons('l', Cons('l', r)))) -> (JSNull, r)
    _ -> cs.number

fun members(cs: input, acc: list<(string, json)>): <exn,div> (json, input)
  match cs
    Cons('}', r) | acc.is-nil -> (JSObj([]), r)
    Cons('"', r) ->
      val (k, r2) = r.str([])
      match r2.ws
        Cons(':', r3) ->
          val (v, r4) = r3.ws.value
          val acc' = Cons((k, v), acc)
          match r4.ws
            Cons(',', r5) -> r5.ws.members(acc')
            Cons('}', r5) -> (JSObj(acc'.reverse), r5)
            other -> fail("expecting ',' or '}'", other)
        other -> fail("expecting ':'", other)
    other -> fail("expecting a field name", other)

fun elements(cs: input, acc: list<json>): <exn,div> (json, input)
  match cs
    Cons(']', r) | acc.is-nil -> (JSList([]), r)
    _ ->
      val (v, r) = cs.value
      val acc' = Cons(v, acc)
      match r.ws
        Cons(',', r2) -> r2.ws.elements(acc')
        Cons(']', r2) -> (JSList(acc'.reverse), r2)
        other -> fail("expecting ',' or ']'", other)

// The opening quote is already consumed.
fun str(cs: input, acc: list<char>): <exn,div> (string, input)
  match cs
    Nil -> fail("unterminated string", cs)
    Cons('"', r) -> (acc.reverse.string, r)
    Cons('\\', Cons('u', r)) ->
      val (u, r2) = r.hex4
      // A UTF-16 surrogate pair spells one code point as two escapes.
      if u >= 0xD800 && u < 0xDC00 then
        match r2
          Cons('\\', Cons('u', r3)) ->
            val (lo, r4) = r3.hex4
            if lo >= 0xDC00 && lo < 0xE000
              then r4.str(Cons((0x10000 + (u - 0xD800) * 0x400 + (lo - 0xDC00)).char, acc))
              else fail("unpaired surrogate", cs)
          _ -> fail("unpaired surrogate", cs)
      else r2.str(Cons(u.char, acc))
    Cons('\\', Cons(e, r)) ->
      val c = match e
        'n' -> '\n'
        't' -> '\t'
        'r' -> '\r'
        'b' -> '\x08'
        'f' -> '\x0C'
        '"' -> '"'
        '\\' -> '\\'
        '/' -> '/'
        _ -> fail("bad escape", cs)
      r.str(Cons(c, acc))
    Cons(c, r) -> r.str(Cons(c, acc))

fun hex4(cs: input): exn (int, input)
  val ds = cs.take(4)
  if ds.length < 4 then fail("bad \\u escape", cs)
  val n = ds.foldl(0) fn(n, c)
    val d = if c >= '0' && c <= '9' then c.int - '0'.int
            elif c >= 'a' && c <= 'f' then c.int - 'a'.int + 10
            elif c >= 'A' && c <= 'F' then c.int - 'A'.int + 10
            else fail("bad \\u escape", cs)
    n * 16 + d
  (n, cs.drop(4))

fun number(cs: input): exn (json, input)
  val (tok, rest) = cs.span(fn(c) c.is-digit || c == '-' || c == '+' || c == '.' || c == 'e' || c == 'E')
  val s = tok.string
  if tok.is-nil then fail("unexpected input", cs)
  elif tok.any(fn(c) c == '.' || c == 'e' || c == 'E') then
    match s.parse-float64
      Just(d) -> (JSNum(d), rest)
      Nothing -> fail("bad number", cs)
  else match s.parse-int
    Just(i) -> (JSInt(i), rest)
    Nothing -> fail("bad number", cs)
