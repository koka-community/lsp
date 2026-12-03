#!/usr/bin/env python3
# End-to-end test of examples/txt-server: drives the built server over stdio the way an editor does.
#
#   python3 test/txt-server-test.py <path to the built txt-server>
import json, subprocess, sys

def frame(msg):
    body = json.dumps(msg).encode()
    return b"Content-Length: %d\r\n\r\n" % len(body) + body

def read_messages(data):
    msgs = []
    while data:
        head, _, rest = data.partition(b"\r\n\r\n")
        n = int(head.split(b":")[1])
        msgs.append(json.loads(rest[:n]))
        data = rest[n:]
    return msgs

uri = "file:///tmp/notes.txt"
text = "# Notes\nhello world hello\n" + "x" * 90 + "\nTODO: finish\n"
requests = [
    {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"processId": None, "rootUri": None, "capabilities": {}}},
    {"jsonrpc": "2.0", "method": "initialized", "params": {}},
    {"jsonrpc": "2.0", "method": "textDocument/didOpen", "params": {"textDocument": {"uri": uri, "languageId": "plaintext", "version": 1, "text": text}}},
    {"jsonrpc": "2.0", "id": 2, "method": "textDocument/hover", "params": {"textDocument": {"uri": uri}, "position": {"line": 1, "character": 2}}},
    {"jsonrpc": "2.0", "id": 3, "method": "textDocument/completion", "params": {"textDocument": {"uri": uri}, "position": {"line": 1, "character": 0}}},
    {"jsonrpc": "2.0", "id": 4, "method": "textDocument/documentSymbol", "params": {"textDocument": {"uri": uri}}},
    {"jsonrpc": "2.0", "method": "textDocument/didChange", "params": {"textDocument": {"uri": uri, "version": 2}, "contentChanges": [{"text": "short\n"}]}},
    {"jsonrpc": "2.0", "id": 5, "method": "textDocument/hover", "params": {"textDocument": {"uri": uri}, "position": {"line": "bad"}}},
    {"jsonrpc": "2.0", "id": 6, "method": "textDocument/rename", "params": {}},
    {"jsonrpc": "2.0", "id": 7, "method": "shutdown"},
    {"jsonrpc": "2.0", "method": "exit"},
]
proc = subprocess.run([sys.argv[1]], input=b"".join(frame(r) for r in requests), capture_output=True, timeout=30)
msgs = read_messages(proc.stdout)
by_id = {m["id"]: m for m in msgs if "id" in m}
notes = [m for m in msgs if "method" in m]
failures = []

def check(name, cond, got):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        failures.append(name)
        print("     got:", json.dumps(got)[:400])

caps = by_id.get(1, {}).get("result", {}).get("capabilities", {})
check("initialize advertises full sync, hover, completion, symbols",
      caps.get("textDocumentSync") == 1 and caps.get("hoverProvider") is True and "completionProvider" in caps and caps.get("documentSymbolProvider") is True, by_id.get(1))
diags = [n["params"]["diagnostics"] for n in notes if n["method"] == "textDocument/publishDiagnostics"]
check("didOpen publishes a long-line warning and a TODO hint",
      len(diags) >= 1 and sorted(d["severity"] for d in diags[0]) == [2, 4], diags)
check("didChange republishes, now clean", len(diags) >= 2 and diags[1] == [], diags)
hover = by_id.get(2, {}).get("result") or {}
check("hover names the word and counts it", "**hello** occurs 2 times" in json.dumps(hover), hover)
items = (by_id.get(3, {}).get("result") or [])
check("completion offers the document's words", {"hello", "world", "Notes"} <= {i["label"] for i in items}, items)
syms = by_id.get(4, {}).get("result") or []
check("document symbols list the heading", [s["name"] for s in syms] == ["Notes"], syms)
check("ill-shaped params are InvalidParams", by_id.get(5, {}).get("error", {}).get("code") == -32602, by_id.get(5))
check("an unhandled request is MethodNotFound", by_id.get(6, {}).get("error", {}).get("code") == -32601, by_id.get(6))
check("shutdown answers null", "result" in by_id.get(7, {}) and by_id[7]["result"] is None, by_id.get(7))
check("the server exits cleanly at exit", proc.returncode == 0, proc.stderr.decode()[-400:])
sys.exit(1 if failures else 0)
