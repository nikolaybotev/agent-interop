#!/bin/bash
# Gated fetch wrapper. Prints NOTE headers (folder= path=), a TIMING line, and the receive exit code.
# Every note goes through interop-verify (layer 1) + interop-policy (layer 2); refused notes are quarantined.
# Exit 1 = something was quarantined.
set -o pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ms(){ python3 -c 'import datetime;print(datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3]+"Z")'; }
S=$(ms)
"$HERE/interop-receive.sh" fetch
rc=$?
echo "TIMING ssh_fetch start=$S end=$(ms) rc=$rc"
exit $rc
