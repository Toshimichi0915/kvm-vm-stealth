#!/bin/bash
set -u
cd "$(dirname "$0")"
GUEST_USER="${GUEST_USER:-$USER}"
./ga.py exec cmd.exe /c "cd /d C:\\Windows\\Temp && C:\\Users\\$GUEST_USER\\Downloads\\vmaware32.exe --json" >/dev/null 2>&1
./ga.py read 'C:\Windows\Temp\results.json' 2>/dev/null | python3 -c '
import json,sys
d=json.load(sys.stdin)
print("detected:", len(d["detected_techniques"]))
for t in d["detected_techniques"]: print("  -", t)
'
