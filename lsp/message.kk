/*----------------------------------------------------------------------------
   Copyright 2026, Koka-Community Authors

   Licensed under the MIT License ("The License"). You may not
   use this file except in compliance with the License. A copy of the License
   can be found in the LICENSE file at the root of this distribution.
----------------------------------------------------------------------------*/

// Typed descriptors of the protocol's requests and notifications.
//
// The generated modules define one per method, such as `text-document-hover : request<hover-params, maybe<hover>>`.
// A descriptor carries the method name and the codecs for its params and result, so a handler only ever sees typed values.
module lsp/message

import lsp/internal/json

abstract struct request<p,r>
  name: string
  params-dec: json -> maybe<p>
  params-enc: p -> json
  result-dec: json -> maybe<r>
  result-enc: r -> json

abstract struct notification<p>
  name: string
  params-dec: json -> maybe<p>
  params-enc: p -> json

pub fun request/method(r: request<p,r>): string
  r.name

pub fun notification/method(n: notification<p>): string
  n.name

// For generated code: the decoders must validate, and return `Nothing` on JSON of the wrong shape.
pub fun unsafe/request(method: string, params-dec: json -> maybe<p>, params-enc: p -> json, result-dec: json -> maybe<r>, result-enc: r -> json): request<p,r>
  Request(method, params-dec, params-enc, result-dec, result-enc)

pub fun unsafe/notification(method: string, params-dec: json -> maybe<p>, params-enc: p -> json): notification<p>
  Notification(method, params-dec, params-enc)

pub fun request/decode-params(r: request<p,r>, j: json): maybe<p>
  (r.params-dec)(j)
pub fun request/encode-params(r: request<p,r>, p: p): json
  (r.params-enc)(p)
pub fun request/decode-result(r: request<p,r>, j: json): maybe<r>
  (r.result-dec)(j)
pub fun request/encode-result(r: request<p,r>, x: r): json
  (r.result-enc)(x)
pub fun notification/decode-params(n: notification<p>, j: json): maybe<p>
  (n.params-dec)(j)
pub fun notification/encode-params(n: notification<p>, p: p): json
  (n.params-enc)(p)
