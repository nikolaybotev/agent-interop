#!/bin/bash
# Usage: doorbell_step1.sh <body file already saved>  -> prints timing lines + VERIFY result; exit = verifier exit
# The body's message is printed only after the envelope verified; a rejected body is never echoed.
HERE=$(cd "$(dirname "$0")" && pwd)
ms(){ python3 -c 'import datetime;print(datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3]+"Z")'; }
B="$1"; S1=$(ms)
python3 "$HERE/verify_peer.py" --body "$B"; rc=$?
S2=$(ms)
if [ "$rc" -eq 0 ]; then
python3 - "$B" <<'P'
import json,sys
d=json.load(open(sys.argv[1]));print("DOORBELL uuid=%s ts=%s message=%s"%(d.get("uuid"),d.get("ts"),d.get("message")))
P
fi
echo "TIMING verify start=$S1 end=$S2 rc=$rc"
exit $rc
