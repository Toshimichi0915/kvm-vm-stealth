#!/bin/bash
# ゲストで VMAware を JSON モードで実行し、検出されたチェック名だけを出す
# 使い方: ./vmaware-check.sh
set -u
cd "$(dirname "$0")"
./ga.py exec cmd.exe /c "cd /d C:\\Windows\\Temp && C:\\Users\\toshimichi\\Downloads\\vmaware32.exe --json" >/dev/null 2>&1
./ga.py read 'C:\Windows\Temp\results.json' 2>/dev/null | python3 -c '
import json,sys
d=json.load(sys.stdin)
print("detected:", len(d["detected_techniques"]))
for t in d["detected_techniques"]: print("  -", t)
'
