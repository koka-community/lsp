/*----------------------------------------------------------------------------
   Copyright 2026, Koka-Community Authors

   Licensed under the MIT License ("The License"). You may not
   use this file except in compliance with the License. A copy of the License
   can be found in the LICENSE file at the root of this distribution.
----------------------------------------------------------------------------*/

// A blocking stdio transport: how editors usually start a language server.
module lsp/stdio

extern import
  c file "stdio-inline.c"

// The next chunk of stdin; an empty result means end of input.
// Bytes, not a string: a chunk can end in the middle of a UTF-8 sequence.
pub extern read-chunk(): io bytes
  c "kk_lsp_stdin_read"

pub extern write-bytes(b: bytes): io ()
  c "kk_lsp_stdout_write"

// Takes fd 1 for the protocol and sends any other output to stderr.
// Call it once, before the first message is written.
pub extern claim-stdout(): io ()
  c "kk_lsp_stdout_claim"
