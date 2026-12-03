/*----------------------------------------------------------------------------
   Copyright 2026, Koka-Community Authors

   Licensed under the MIT License ("The License"). You may not
   use this file except in compliance with the License. A copy of the License
   can be found in the LICENSE file at the root of this distribution.
----------------------------------------------------------------------------*/

// Typed JSON values.
//
// A `t-json<t>` is a JSON value known to have the shape that the phantom tag `t` names.
// Every protocol type is an alias of one, such as `alias position = t-json<json-position>`.
// Its smart constructors and accessors are the only way to build or read it, so the shape holds by construction for values built here, and by validation (`lsp/server`) for values received.
module lsp/t-json

import lsp/internal/json

// The constructor is named explicitly, so its name is the same under either constructor naming convention.
abstract type t-json<t>
  TJson(js: json)

// The JSON a protocol value was received as, which its lazy constructor holds until the value is matched.
// Only `unsafe/` functions make or read one, so the API does not depend on this JSON representation.
abstract type wire
  Wire(wjs: json)

pub fun unsafe/wire(j: json): wire
  Wire(j)

pub fun unsafe/wire-json(w: wire): json
  w.wjs

// The protocol's `LSPAny`: any JSON value, with no shape promised.
pub type json-any
pub alias lsp-any = t-json<json-any>

pub fun t-json/(==)(a: t-json<t>, b: t-json<t>): bool
  a.js == b.js

pub fun t-json/show(v: t-json<t>): string
  v.js.show

// Re-tags a value without checking its shape.
// This is how generated code wraps JSON it has validated, and how a user steps outside the typed API knowingly.
pub fun unsafe/t-json(j: json): t-json<t>
  TJson(j)

pub fun unsafe/json(v: t-json<t>): json
  v.js

// Any typed value is an `LSPAny`.
pub fun any/lsp-any(v: t-json<t>): lsp-any
  TJson(v.js)
pub fun int/lsp-any(i: int): lsp-any
  TJson(JSInt(i))
pub fun string/lsp-any(s: string): lsp-any
  TJson(JSString(s))
pub fun bool/lsp-any(b: bool): lsp-any
  TJson(JSBool(b))
pub fun list/lsp-any(xs: list<lsp-any>): lsp-any
  TJson(JSList(xs.map(fn(x) x.js)))
pub fun object/lsp-any(fields: list<(string, lsp-any)>): lsp-any
  TJson(JSObj(fields.map(fn((k, v)) (k, v.js))))
pub val lsp-any/null : lsp-any = TJson(JSNull)

// Reading an `LSPAny`: the kind of JSON value it holds.
pub type lsp-any-view
  lsp-any/Null
  lsp-any/Bool(b: bool)
  lsp-any/Int(i: int)
  lsp-any/Number(d: float64)
  lsp-any/String(s: string)
  lsp-any/List(items: list<lsp-any>)
  lsp-any/Object(fields: list<(string, lsp-any)>)

pub fun lsp-any/view(v: lsp-any): lsp-any-view
  match v.js
    JSNull -> lsp-any/Null
    JSBool(b) -> lsp-any/Bool(b)
    JSInt(i) -> lsp-any/Int(i)
    JSNum(d) -> lsp-any/Number(d)
    JSString(s) -> lsp-any/String(s)
    JSList(xs) -> lsp-any/List(xs.map(TJson))
    JSObj(fs) -> lsp-any/Object(fs.map(fn((k, x)) (k, TJson(x))))
