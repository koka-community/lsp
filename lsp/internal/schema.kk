/*----------------------------------------------------------------------------
   Copyright 2026, Koka-Community Authors

   Licensed under the MIT License ("The License"). You may not
   use this file except in compliance with the License. A copy of the License
   can be found in the LICENSE file at the root of this distribution.
----------------------------------------------------------------------------*/

// Shape checks of protocol values, driven by data.
//
// Every protocol type has a `shape`, a top-level value in `lsp/protocol/internal/validate`, and `conforms` interprets it.
// A shape refers to another type's by its index in that module's list of shapes, since top-level values cannot refer to each other recursively.
// A table and one interpreter compile far faster than one validator function per type: those form a single recursion group of hundreds of functions.
module lsp/internal/schema

import std/core/undiv
import lsp/internal/json

pub type shape
  SInt
  SNum
  SString
  SBool
  SNull
  SAny
  // The protocol type at this index of the table.
  SRef(index: int)
  SList(elem: shape)
  SMap(value: shape)
  STuple(items: list<shape>)
  SNullable(inner: shape)
  SStr(s: string)
  SIntV(i: int)
  SBoolV(b: bool)
  // An object with these required fields; optional fields are checked when they are read.
  SObj(required: list<(string, shape)>)
  // A union: validation accepts any value here, since a client of a newer protocol version may send an alternative this model lacks; decoding gives it as `Unknown`.
  SOr(alts: list<shape>)
  // A string or integer enumeration; validation checks only that the value is a string or integer, and decoding gives a value this model lacks as `Other`.
  SEnum(is-string: bool, values: list<json>)

// Recursion only descends into strictly smaller JSON, or follows an `SRef` (a table entry whose own checks descend further), so it terminates on the finite table.
// Validation: required fields are present and have their declared shape, all the way down.
pub fun conforms(j: json, s: shape, table: list<shape>): bool
  with pretend-no-div
  check(j, s, table, -1, False)

// Telling union alternatives apart: two levels of required fields, literal fields and enumeration values must match exactly.
// Two levels separate every union in the protocol, and a whole-subtree check would cost as much as validating it again.
pub fun conforms-shallow(j: json, s: shape, table: list<shape>): bool
  with pretend-no-div
  check(j, s, table, 2, True)

// `depth` counts the object and list levels still to check (negative: all of them); `strict` checks union alternatives and enumeration values.
fun check(j: json, s: shape, table: list<shape>, depth: int, strict: bool): div bool
  if depth == 0 then return True
  val d = depth - 1
  match s
    SInt -> match j { JSInt -> True; _ -> False }
    SNum -> match j { JSInt -> True; JSNum -> True; _ -> False }
    SString -> match j { JSString -> True; _ -> False }
    SBool -> match j { JSBool -> True; _ -> False }
    SNull -> match j { JSNull -> True; _ -> False }
    SAny -> True
    SRef(i) -> match table[i] { Just(t) -> check(j, t, table, depth, strict); Nothing -> False }
    SList(e) -> match j { JSList(xs) -> xs.all(fn(x) check(x, e, table, d, strict)); _ -> False }
    SMap(v) -> match j { JSObj(fs) -> fs.all(fn((_, x)) check(x, v, table, d, strict)); _ -> False }
    STuple(ts) -> match j
      JSList(xs) -> xs.length == ts.length && zipwith(xs, ts, fn(x, t) check(x, t, table, d, strict)).all(id)
      _ -> False
    SNullable(t) -> match j { JSNull -> True; _ -> check(j, t, table, depth, strict) }
    SStr(v) -> match j { JSString(x) -> x == v; _ -> False }
    SIntV(v) -> match j { JSInt(x) -> x == v; _ -> False }
    SBoolV(v) -> match j { JSBool(x) -> x == v; _ -> False }
    SObj(req) -> match j
      JSObj(fs) -> req.all(fn((k, t)) match fs.lookup(fn(f) f == k) { Just(x) -> check(x, t, table, d, strict); Nothing -> False })
      _ -> False
    SOr(alts) -> !strict || alts.any(fn(t) check(j, t, table, depth, strict))
    SEnum(is-string, values) -> match j
      JSString | is-string -> !strict || values.is-nil || values.any(fn(v) v == j)
      JSInt | !is-string -> !strict || values.is-nil || values.any(fn(v) v == j)
      _ -> False
