#!/bin/sh
# The probe should not disclose the CLI's output, even on a failed second read.
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d .build/orca-mock.XXXXXX)
trap 'rm -f "$work/orca" "$work/stderr" "$work/report" && rmdir "$work"' 0
cat > "$work/orca" <<'STUB'
#!/bin/sh
set -eu
[ "$#" -eq 5 ] && [ "$1 $2 $3 $5" = "agent list --environment --json" ] || exit 3
case "$4" in
    local|paired)
        printf '{"ok":true,"result":{"truncated":false,"agents":[{"orcaSessionId":"private","hostId":"%s","state":"working","title":"private"}],"hostScope":{"hostIds":["%s"],"omittedHostIds":[],"omittedHostSelectors":[]}}}\n' "$4" "$4" ;;
    invalid) printf 'private\n' ;;
    offline)
        printf '{"ok":false,"error":{"code":"remote_runtime_unavailable","message":"private"}}\n'
        printf 'private\n' >&2
        exit 1 ;;
    *) exit 3 ;;
esac
STUB
chmod +x "$work/orca"
export PATH="$PWD/$work:$PATH"
for name in offline invalid paired; do
    result=0
    sh scripts/check-orca.sh --environment "$name" >"$work/report" 2>"$work/stderr" || result=$?
    if grep -Fq 'private' "$work/report" "$work/stderr"; then
        echo 'Orca probe exposed CLI data' >&2
        exit 1
    fi
    python3 - "$name" "$result" "$work/report" <<'PY'
import json, sys

name, code, path = sys.argv[1:]
if int(code) != (0 if name == 'paired' else 2):
    sys.exit('Orca probe returned the wrong status for ' + name)
with open(path) as output:
    report = json.load(output)
if report['local']['working'] != 1:
    sys.exit('Missing local result')
if name == 'paired':
    if report['comparison']['working'] != 1 or 'comparisonError' in report:
        sys.exit('Missing remote result')
elif 'comparison' in report or report.get('comparisonError') != ('unavailable' if name == 'offline' else 'invalidResponse'):
    sys.exit('Remote failure was misreported')
PY
done
printf 'OK Orca probe keeps the local count and drops private fields\n'
