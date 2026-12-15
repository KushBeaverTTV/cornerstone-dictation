#!/usr/bin/env bash
# Checks dictation-helpers.sh with and without the helper on PATH.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
probe="$here/dictation-helpers.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail=0

assert_eq() {
  if [[ $1 == "$2" ]]; then echo "ok   - $3"; else echo "FAIL - $3: got '$1', want '$2'"; fail=1; fi
}

empty="$tmp/empty"; mkdir -p "$empty"
out=$(/usr/bin/env -i PATH="$empty:/usr/bin:/bin" bash "$probe")
assert_eq "$out" "missing" "helper absent reports missing"

present="$tmp/present"; mkdir -p "$present"
printf '#!/usr/bin/env bash\nexit 0\n' > "$present/omarchy-dictation-cornerstone"
chmod +x "$present/omarchy-dictation-cornerstone"
out=$(/usr/bin/env -i PATH="$present:/usr/bin:/bin" bash "$probe")
assert_eq "$out" "ok" "helper present reports ok"

exit $fail
