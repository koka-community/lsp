/*----------------------------------------------------------------------------
   Copyright 2026, Koka-Community Authors

   Licensed under the MIT License ("The License"). You may not
   use this file except in compliance with the License. A copy of the License
   can be found in the LICENSE file at the root of this distribution.
----------------------------------------------------------------------------*/

// Helpers that the generated protocol modules are written in.
//
// Decoders (`j-int`, `j-req`, ...) are total and assume the value was validated: a typed value's shape holds by construction or by validation.
// On a value that breaks that invariant (only reachable through `unsafe/t-json`) they return a neutral default instead of failing.
// Shapes are checked by `lsp/internal/schema`.
module lsp/internal/codec

import std/num/float64
pub import lsp/internal/json

// decoders

pub fun j-req(j: json, key: string): json
  j.field(key).default(JSNull)

// An optional field reads as `Nothing` when it is absent, null, or not of its declared shape.
pub fun j-opt(j: json, key: string, valid: json -> bool, dec: json -> a): maybe<a>
  match j.field(key)
    Just(JSNull) -> Nothing
    Just(x) -> if valid(x) then Just(dec(x)) else Nothing
    Nothing -> Nothing

pub fun j-is-null(j: json): bool
  match j { JSNull -> True; _ -> False }

pub fun j-int(j: json): int
  match j { JSInt(i) -> i; JSNum(d) -> d.truncate.int; _ -> 0 }
pub fun j-num(j: json): float64
  match j { JSNum(d) -> d; JSInt(i) -> i.float64; _ -> 0.0 }
pub fun j-string(j: json): string
  match j { JSString(s) -> s; _ -> "" }
pub fun j-bool(j: json): bool
  match j { JSBool(b) -> b; _ -> False }
pub fun j-list(j: json): list<json>
  match j { JSList(xs) -> xs; _ -> [] }
pub fun j-fields(j: json): list<(string, json)>
  match j { JSObj(fs) -> fs; _ -> [] }
pub fun j-at(j: json, i: int): json
  j.j-list.drop(i).head.default(JSNull)

// encoders

pub fun j-obj(fields: list<maybe<(string, json)>>): json
  JSObj(fields.concat-maybe)
