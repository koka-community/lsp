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

abstract struct t-json<t>(js: json)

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
  T-json(j)

pub fun unsafe/json(v: t-json<t>): json
  v.js

// Any typed value is an `LSPAny`.
pub fun any/lsp-any(v: t-json<t>): lsp-any
  T-json(v.js)
pub fun int/lsp-any(i: int): lsp-any
  T-json(JSInt(i))
pub fun string/lsp-any(s: string): lsp-any
  T-json(JSString(s))
pub fun bool/lsp-any(b: bool): lsp-any
  T-json(JSBool(b))
pub fun list/lsp-any(xs: list<lsp-any>): lsp-any
  T-json(JSList(xs.map(fn(x) x.js)))
pub fun object/lsp-any(fields: list<(string, lsp-any)>): lsp-any
  T-json(JSObj(fields.map(fn((k, v)) (k, v.js))))
pub val lsp-any/null : lsp-any = T-json(JSNull)

// Reading an `LSPAny`: the kind of JSON value it holds.
pub type lsp-any-view
  Any-null
  Any-bool(b: bool)
  Any-int(i: int)
  Any-number(d: float64)
  Any-string(s: string)
  Any-list(items: list<lsp-any>)
  Any-object(fields: list<(string, lsp-any)>)

pub fun lsp-any/view(v: lsp-any): lsp-any-view
  match v.js
    JSNull -> Any-null
    JSBool(b) -> Any-bool(b)
    JSInt(i) -> Any-int(i)
    JSNum(d) -> Any-number(d)
    JSString(s) -> Any-string(s)
    JSList(xs) -> Any-list(xs.map(T-json))
    JSObj(fs) -> Any-object(fs.map(fn((k, x)) (k, T-json(x))))
