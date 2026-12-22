"""Runs rust-analyzer as an editor does, for the check rust_project of tests.nix.

Usage: rust-analyzer-test.py DIR EDITED_FILE OLD NEW [CODE]

Opens the workspace in DIR, and prints as JSON:

- `errors`: the errors that rust-analyzer finds itself in EDITED_FILE,
- `definitions`: where "go to definition" leads for each `// definition: <text>`
  comment line in EDITED_FILE, by <text>,
- `runnables`: the commands behind *Run* and *Run Test*, by label, for all
  files that end in .rs in DIR,
- `check`: the messages of the check command, after replacing OLD by NEW in
  EDITED_FILE and saving it. Waits for one with the code CODE, and is `[]` if
  there is no CODE.

With rust-analyzer in PATH. It must not need anything else.
"""

import json
import queue
import subprocess
import sys
import threading
import time
from pathlib import Path

TIMEOUT = 120


class Editor:
    def __init__(self, root):
        self.root = root
        self.process = subprocess.Popen(
            ["rust-analyzer"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd=root
        )
        self.messages = queue.Queue()
        self.id = 0
        self.published = {}
        self.quiescent = False
        threading.Thread(target=self.read, daemon=True).start()
        self.request(
            "initialize",
            {
                "processId": None,
                "rootUri": root.as_uri(),
                "workspaceFolders": [{"uri": root.as_uri(), "name": "test"}],
                "capabilities": {"experimental": {"serverStatusNotification": True}},
            },
        )
        self.notify("initialized", {})

    def send(self, message):
        body = json.dumps({"jsonrpc": "2.0", **message}).encode()
        self.process.stdin.write(b"Content-Length: %d\r\n\r\n%s" % (len(body), body))
        self.process.stdin.flush()

    def read(self):
        while True:
            length = 0
            while line := self.process.stdout.readline().strip():
                name, value = line.split(b":")
                if name.lower() == b"content-length":
                    length = int(value)
            if not length:
                self.messages.put(None)
                return
            self.messages.put(json.loads(self.process.stdout.read(length)))

    def handle_until(self, done, what):
        """Handles messages until done(message) returns something."""
        deadline = time.monotonic() + TIMEOUT
        while True:
            try:
                message = self.messages.get(timeout=max(0, deadline - time.monotonic()))
            except queue.Empty:
                sys.exit(f"rust-analyzer: timeout waiting for {what}: {self.published}")
            if message is None:
                sys.exit(f"rust-analyzer ended while waiting for {what}")
            method, params = message.get("method"), message.get("params", {})
            if method == "textDocument/publishDiagnostics":
                self.published[params["uri"]] = params["diagnostics"]
            elif method == "experimental/serverStatus":
                self.quiescent = params["quiescent"]
                if params["health"] == "error":
                    sys.exit(f"rust-analyzer: {params.get('message')}")
            elif method == "window/showMessage":
                print("rust-analyzer:", params["message"], file=sys.stderr)
            if method and "id" in message:
                self.send({"id": message["id"], "result": None})
            result = done(message)
            if result is not None:
                return result

    def notify(self, method, params):
        self.send({"method": method, "params": params})

    def request(self, method, params):
        self.id += 1
        self.send({"id": self.id, "method": method, "params": params})
        answer = self.handle_until(
            lambda m: m if m.get("id") == self.id and "method" not in m else None, method
        )
        if "error" in answer:
            if answer["error"]["code"] not in (-32801, -32802):
                sys.exit(f"rust-analyzer: {method}: {answer['error']}")
            # Content modified, or cancelled by the server: ask again.
            time.sleep(0.5)
            return self.request(method, params)
        return answer["result"]

    def wait_until_loaded(self):
        self.handle_until(lambda _: self.quiescent or None, "the project to load")

    def open(self, path):
        text = path.read_text()
        self.notify(
            "textDocument/didOpen",
            {
                "textDocument": {
                    "uri": path.as_uri(),
                    "languageId": "rust",
                    "version": 1,
                    "text": text,
                }
            },
        )
        return {"textDocument": {"uri": path.as_uri()}}


def main():
    root, file = Path(sys.argv[1]).resolve(), sys.argv[2]
    old, new = sys.argv[3:5]
    code = sys.argv[5] if len(sys.argv) > 5 else None
    path = root / file
    text = path.read_text()
    editor = Editor(root)
    document = editor.open(path)
    editor.wait_until_loaded()

    pulled = editor.request("textDocument/diagnostic", document)
    errors = [d for d in pulled["items"] if d["severity"] == 1]

    definitions = {}
    for line in text.splitlines():
        if line.startswith("// definition: "):
            needle = line.removeprefix("// definition: ")
            before = text[: text.index(needle, text.index("\n\n"))]
            position = {
                "line": before.count("\n"),
                "character": len(before) - before.rfind("\n") - 1,
            }
            found = editor.request(
                "textDocument/definition", {**document, "position": position}
            )
            definitions[needle] = [d.get("uri") or d["targetUri"] for d in found]

    runnables = {}
    for source in sorted(root.rglob("*.rs")):
        if "target" in source.parts:
            continue
        for runnable in editor.request("experimental/runnables", editor.open(source)):
            runnables[f"{source.relative_to(root)}: {runnable['label']}"] = runnable["args"]

    check = []
    if code:
        assert old in text
        path.write_text(text.replace(old, new))
        editor.notify(
            "textDocument/didChange",
            {
                "textDocument": {"uri": path.as_uri(), "version": 2},
                "contentChanges": [{"text": path.read_text()}],
            },
        )
        editor.notify("textDocument/didSave", document)

        def from_check(_):
            found = [d for d in editor.published.get(path.as_uri(), []) if d.get("source") == "rustc"]
            return found if any(d.get("code") == code for d in found) else None

        check = editor.handle_until(from_check, f"the error {code} of the check")
        path.write_text(text)

    def short(diagnostics):
        return [
            {
                "code": d.get("code"),
                "line": d["range"]["start"]["line"] + 1,
                "message": d["message"],
            }
            for d in diagnostics
        ]

    print(
        json.dumps(
            {
                "errors": short(errors),
                "definitions": definitions,
                "runnables": runnables,
                "check": short(check),
            },
            indent=2,
        )
    )
    editor.process.kill()


main()
