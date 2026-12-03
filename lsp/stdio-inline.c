/*----------------------------------------------------------------------------
   Copyright 2026, Koka-Community Authors

   Licensed under the MIT License ("The License"). You may not
   use this file except in compliance with the License. A copy of the License
   can be found in the LICENSE file at the root of this distribution.
----------------------------------------------------------------------------*/

/* Blocking stdio for the JSON-RPC transport (see stdio.kk). */
#ifdef _WIN32
#include <io.h>
#define kk_lsp_read  _read
#define kk_lsp_write _write
#define kk_lsp_dup   _dup
#define kk_lsp_dup2  _dup2
#else
#include <unistd.h>
#include <errno.h>
#include <poll.h>
#define kk_lsp_read  read
#define kk_lsp_write write
#define kk_lsp_dup   dup
#define kk_lsp_dup2  dup2
#endif

static int kk_lsp_out_fd = 1;

/* Any stray write to fd 1 (a debug println, a C library warning) would corrupt the protocol stream.
   So the protocol takes a private duplicate of fd 1 and points fd 1 at stderr. */
static kk_unit_t kk_lsp_stdout_claim(kk_context_t* ctx) {
  kk_unused(ctx);
  int fd = kk_lsp_dup(1);
  if (fd >= 0) { kk_lsp_out_fd = fd; kk_lsp_dup2(2, 1); }
  return kk_Unit;
}

/* The next chunk of stdin; an empty result means end of input. */
static kk_bytes_t kk_lsp_stdin_read(kk_context_t* ctx) {
  uint8_t buf[64*1024];
  for (;;) {
    kk_ssize_t n = (kk_ssize_t)kk_lsp_read(0, buf, sizeof(buf));
    if (n > 0) return kk_bytes_alloc_len(n, n, buf, NULL, ctx);
#ifndef _WIN32
    if (n < 0 && errno == EINTR) continue;
    /* A client may hand us a non-blocking pipe (O_NONBLOCK is shared through the open file description). */
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
      struct pollfd pfd = { 0, POLLIN, 0 };
      poll(&pfd, 1, -1);
      continue;
    }
#endif
    return kk_bytes_empty();
  }
}

/* A short write must not truncate a frame, or the client reads the rest of the body where it expects a header. */
static kk_unit_t kk_lsp_stdout_write(kk_bytes_t b, kk_context_t* ctx) {
  kk_ssize_t len;
  const uint8_t* p = kk_bytes_buf_borrow(b, &len, ctx);
  kk_ssize_t off = 0;
  while (off < len) {
    kk_ssize_t n = (kk_ssize_t)kk_lsp_write(kk_lsp_out_fd, p + off, (size_t)(len - off));
    if (n > 0) { off += n; continue; }
#ifndef _WIN32
    if (n < 0 && errno == EINTR) continue;
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
      struct pollfd pfd = { kk_lsp_out_fd, POLLOUT, 0 };
      poll(&pfd, 1, -1);
      continue;
    }
#endif
    break;  /* the peer is gone */
  }
  kk_bytes_drop(b, ctx);
  return kk_Unit;
}
