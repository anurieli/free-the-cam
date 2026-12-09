#!/bin/bash
# Copies the How to card's words into docs/CAPABILITIES.md.
cd "$(dirname "$0")/.."
swift test --filter testDocsCarry 2>&1 | python3 -c '
import re, sys
out, key, path = sys.stdin.read(), "Put this in CAPABILITIES.md:\n", "docs/CAPABILITIES.md"
i = out.find(key)
if i < 0: sys.exit("\n".join(l for l in out.splitlines() if "error:" in l) or 0)
new = out[i + len(key):]
new = new[:re.search(r"\n(Test Case|\S*<unknown>|/)", new).start()].rstrip()
doc = open(path).read()
a, b = doc.index("### What you can do"), doc.index("## Where a take goes")
open(path, "w").write(doc[:a] + new + "\n\n" + doc[b:])
'
