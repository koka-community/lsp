/*----------------------------------------------------------------------------
   Copyright 2026, Koka-Community Authors

   Licensed under the MIT License ("The License"). You may not
   use this file except in compliance with the License. A copy of the License
   can be found in the LICENSE file at the root of this distribution.
----------------------------------------------------------------------------*/

// A language server's message loop.
//
//   serve-stdio([
//     initialize.on fn(params) initialize-result(server-capabilities(...)),
//     text-document-hover.on fn(params) ...,
//   ])
//
// Handlers see only typed values: the loop validates params before a handler runs, and answers a request whose params have the wrong shape with an InvalidParams error.
// The loop answers `shutdown` and stops at `exit` unless a handler for them is given.
module lsp/server

import std/core/undiv
import lsp/internal/json
import lsp/message
import lsp/stdio

// Sends messages to the client while a handler runs.
pub effect lsp-client
  fun send-payload(payload: string): ()

pub fun notify(n: notification<p>, params: p): lsp-client ()
  send-payload(JSObj([("jsonrpc", JSString("2.0")), ("method", JSString(n.method)), ("params", n.encode-params(params))]).show)

type outcome
  Reply(result: json)
  Failed(code: int, message: string)
  Done

// JSON-RPC error codes
val parse-error = -32700
val method-not-found = -32601
val invalid-params = -32602
val internal-error = -32603

abstract type method-handler<e>
  MethodHandler(name: string, run: json -> <lsp-client|e> outcome)

// Handles requests for `r`. An exception the handler raises is answered with an InternalError response.
pub fun request/on(r: request<p,a>, f: p -> <lsp-client,exn|e> a): method-handler<e>
  MethodHandler(r.method) fn(params)
    match r.decode-params(params)
      Nothing -> Failed(invalid-params, "invalid params for " ++ r.method)
      Just(p) -> match try(fn() f(p))
        Ok(x) -> Reply(r.encode-result(x))
        Error(err) -> Failed(internal-error, err.message)

// Handles notifications `n`; ill-shaped params and exceptions are dropped, since a notification has no response.
pub fun notification/on(n: notification<p>, f: p -> <lsp-client,exn|e> ()): method-handler<e>
  MethodHandler(n.method) fn(params)
    match n.decode-params(params)
      Nothing -> Done
      Just(p) -> match try(fn() f(p))
        _ -> Done

fun response(id: json, result: json): string
  JSObj([("jsonrpc", JSString("2.0")), ("id", id), ("result", result)]).show

fun error-response(id: json, code: int, msg: string): string
  JSObj([("jsonrpc", JSString("2.0")), ("id", id), ("error", JSObj([("code", JSInt(code)), ("message", JSString(msg))]))]).show

// Runs the message loop until `exit` or the end of input.
// The handlers and the transport share one effect row, which has `exn` and `div` because reading and framing may fail and the loop need not end.
pub fun serve(handlers: list<method-handler<<div,exn|e>>>, read: () -> <div,exn|e> bytes, write: bytes -> <div,exn|e> ()): <div,exn|e> ()
  val client = handler
    fun send-payload(payload) write(frame(payload))
  fun loop(buf: bytes)
    match take-message(buf)
      Just((payload, rest)) ->
        if client({ dispatch(handlers, payload) }) then loop(rest)
      Nothing ->
        val chunk = read()
        if !chunk.is-empty then loop(buf ++ chunk)
  loop(bytes/empty)

pub fun serve-stdio(handlers: list<method-handler<<io|e>>>): <io|e> ()
  claim-stdout()
  serve(handlers, read-chunk, write-bytes)

// Handles one message; `False` once the client has sent `exit`.
fun dispatch(handlers: list<method-handler<<div,exn|e>>>, payload: string): <lsp-client,div,exn|e> bool
  match try(fn() parse(payload))
    Error(_) ->
      send-payload(error-response(JSNull, parse-error, "invalid JSON"))
      True
    Ok(msg) ->
      val method = match msg.field("method") { Just(JSString(s)) -> s; _ -> "" }
      val params = msg.field("params").default(JSNull)
      val found = handlers.find(fn(h) h.name == method)
      match msg.field("id")
        Just(id) | method != "" ->
          match found
            Nothing ->
              if method == "shutdown" then send-payload(response(id, JSNull))
              else send-payload(error-response(id, method-not-found, "method not found: " ++ method))
            Just(h) -> match (h.run)(params)
              Reply(r) -> send-payload(response(id, r))
              Failed(code, m) -> send-payload(error-response(id, code, m))
              Done -> send-payload(response(id, JSNull))
          True
        Just(_) -> True   // a response to a request this server sent
        Nothing ->
          match found
            Just(h) -> { val _ = (h.run)(params); () }
            Nothing -> ()
          method != "exit"

//----------------------------------------------------------------------
// framing: `Content-Length: n\r\n\r\n` followed by n bytes of UTF-8 JSON
//----------------------------------------------------------------------

fun frame(payload: string): bytes
  val body = payload.bytes
  ("Content-Length: " ++ body.length.show ++ "\r\n\r\n").bytes ++ body

// The first complete message in `buf` and the bytes after it; `Nothing` until all of it has arrived.
fun take-message(buf: bytes): <div,exn> maybe<(string, bytes)>
  match buf.header-end(0)
    Nothing -> Nothing
    Just(end) ->
      val header = buf.subbytes(0, end).string
      match header.content-length
        Nothing -> throw("lsp: message header without a Content-Length: " ++ header.show)
        Just(n) ->
          val rest = buf.subbytes(end)
          if rest.length < n then Nothing
          else Just((rest.subbytes(0, n).string, rest.subbytes(n)))

// The index just past the blank line that ends the header (`\r\n\r\n`, or `\n\n` from hand-written tests).
fun header-end(b: bytes, i: int): <div,exn> maybe<int>
  if i + 1 >= b.length then Nothing
  elif b[i] == 10 && b[i + 1] == 10 then Just(i + 2)
  elif i + 3 < b.length && b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10 then Just(i + 4)
  else header-end(b, i + 1)

fun content-length(header: string): maybe<int>
  header.lines.foldl(Nothing) fn(acc, line)
    match acc
      Just -> acc
      Nothing ->
        match line.split(":")
          [k, v] | k.trim.ascii-lower == "content-length" -> v.trim.parse-int
          _ -> Nothing

fun ascii-lower(s: string): string
  s.map(fn(c) if c >= 'A' && c <= 'Z' then (c.int + 32).char else c)
