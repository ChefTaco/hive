#!/usr/bin/env bash
# rollback-crossing.sh: which components a code-only rollback cannot read, on synthetic manifests
# and on the signed releases where the answer is known.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
crossing() { bash "$ROOT/scripts/release/rollback-crossing.sh" "$@"; }
printf '{"components":{"a":{"storageFormat":"a-v1"},"b":{"storageFormat":"b-v1","readableFormats":["b-v1","b-v2"]},"c":{"storageFormat":"c-v1"},"d":{}}}' > "$temporary/from.json"
printf '{"components":{"a":{"storageFormat":"a-v1"},"b":{"storageFormat":"b-v2"},"c":{"storageFormat":"c-v2"},"d":{},"e":{"storageFormat":"e-v1"}}}' > "$temporary/to.json"
[[ $(crossing "$temporary/from.json" "$temporary/to.json") == c ]] || fail 'Only c crosses: a is unchanged, b is readable by the older release, d is unversioned in both and e is new'
[[ -z $(crossing "$temporary/from.json" "$temporary/from.json") ]] || fail 'A release crosses nothing to itself'
if crossing "$temporary/from.json" 2>/dev/null; then fail 'A missing manifest was accepted'; fi
# Signed releases: 3.14.2 -> 3.14.3 rolls back; 3.14.3 -> 3.15.0 crosses Oathweave's and HiveSkills' formats.
[[ -z $(crossing "$ROOT/releases/3.14.2.json" "$ROOT/releases/3.14.3.json") ]] || fail '3.14.3 should roll back to 3.14.2'
[[ $(crossing "$ROOT/releases/3.14.3.json" "$ROOT/releases/3.15.0.json" | sort | tr '\n' ' ') == 'hiveskills oathweave ' ]] || fail '3.15.0 should cross the Oathweave and HiveSkills formats'
# 3.15.0 -> 3.15.1 changes no data format, so a binary rollback is allowed.
[[ -z $(crossing "$ROOT/releases/3.15.0.json" "$ROOT/releases/3.15.1.json") ]] || fail '3.15.1 should roll back to 3.15.0'
# 3.15.1 -> 3.15.2: Magnus 3.5.0's one migration is not a storage format change and 3.4.1 runs on it.
[[ -z $(crossing "$ROOT/releases/3.15.1.json" "$ROOT/releases/3.15.2.json") ]] || fail '3.15.2 should roll back to 3.15.1'
# 3.15.2 -> 3.15.3: Magnus 3.5.1 has no migration and changes no data format.
[[ -z $(crossing "$ROOT/releases/3.15.2.json" "$ROOT/releases/3.15.3.json") ]] || fail '3.15.3 should roll back to 3.15.2'
# 3.15.3 -> 3.16.0: no product migrates or changes its data format.
[[ -z $(crossing "$ROOT/releases/3.15.3.json" "$ROOT/releases/3.16.0.json") ]] || fail '3.16.0 should roll back to 3.15.3'
# 3.16.0 -> 3.17.0: HiveSkills 1.12.0's managed-format-6 is one-way; Cindertrace's and ChatterMost's
# migrations change no declared storage format.
[[ $(crossing "$ROOT/releases/3.16.0.json" "$ROOT/releases/3.17.0.json") == hiveskills ]] || fail '3.17.0 should cross only the HiveSkills format'
# 3.17.1 pins the products of 3.17.0: from 3.16.0 it crosses the same format, from 3.17.0 none.
[[ $(crossing "$ROOT/releases/3.16.0.json" "$ROOT/releases/3.17.1.json") == hiveskills ]] || fail '3.17.1 from 3.16.0 should cross only the HiveSkills format'
[[ -z $(crossing "$ROOT/releases/3.17.0.json" "$ROOT/releases/3.17.1.json") ]] || fail '3.17.1 from 3.17.0 should cross no format'
# 3.18.0 moves only Magnus, which has no storage format change.
[[ -z $(crossing "$ROOT/releases/3.17.1.json" "$ROOT/releases/3.18.0.json") ]] || fail '3.18.0 from 3.17.1 should cross no format'
[[ -z $(crossing "$ROOT/releases/3.18.0.json" "$ROOT/releases/3.18.1.json") ]] || fail '3.18.1 from 3.18.0 should cross no format'
[[ -z $(crossing "$ROOT/releases/3.18.1.json" "$ROOT/releases/3.18.2.json") ]] || fail '3.18.2 from 3.18.1 should cross no format'
[[ -z $(crossing "$ROOT/releases/3.18.2.json" "$ROOT/releases/3.19.1.json") ]] || fail '3.19.1 from 3.18.2 should cross no format'
[[ -z $(crossing "$ROOT/releases/3.19.1.json" "$ROOT/releases/3.20.0.json") ]] || fail '3.20.0 from 3.19.1 should cross no format'
# A format boundary in an optional product only applies to installations that selected it.
printf '%s\n' '{"components":{"emberpath":{}}}' > "$temporary/selection.json"
[[ -z $(crossing "$ROOT/releases/3.16.0.json" "$ROOT/releases/3.17.0.json" "$temporary/selection.json") ]] || fail 'An uninstalled product prevented rollback'
printf '%s\n' '{"components":{"hiveskills":{}}}' > "$temporary/selection.json"
[[ $(crossing "$ROOT/releases/3.16.0.json" "$ROOT/releases/3.17.0.json" "$temporary/selection.json") == hiveskills ]] || fail 'A selected format crossing was missed'
printf 'Passed: rollback crossings of synthetic and signed releases.\n'
