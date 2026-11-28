#!/usr/bin/env bash
# Every third-party GitHub Action and every Docker image a workflow runs must be pinned
# immutably: an action by its full 40-character commit SHA with a "# vX.Y.Z" comment (which
# Dependabot keeps current), a docker:// action or container image by its sha256 digest. Local
# actions and reusable workflows (./...) are reviewed with the repository and need no pin.
set -Eeuo pipefail

root=${HIVE_ACTION_PINS_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}
shopt -s nullglob globstar
files=("$root"/.github/workflows/*.yml "$root"/.github/workflows/*.yaml "$root"/.github/actions/**/action.yml "$root"/.github/actions/**/action.yaml)
((${#files[@]})) || { echo 'No workflow files found.' >&2; exit 1; }

failed=0
report() { printf '%s:%s: %s\n' "${1#"$root"/}" "$2" "$3" >&2; failed=1; }
for file in "${files[@]}"; do
  number=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    number=$((number + 1))
    if [[ "$line" =~ ^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*([^[:space:]#]+)(.*)$ ]]; then
      reference=${BASH_REMATCH[2]} rest=${BASH_REMATCH[3]}
      reference=${reference#[\"\']} reference=${reference%[\"\']}
      case "$reference" in
        ./*) ;;
        docker://*@sha256:*)
          [[ "$reference" =~ @sha256:[0-9a-f]{64}$ ]] || report "$file" "$number" "docker action without a full digest: $reference" ;;
        docker://*) report "$file" "$number" "docker action not pinned by digest: $reference" ;;
        *)
          if [[ ! "$reference" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40}$ ]]; then
            report "$file" "$number" "action not pinned by a full commit SHA: $reference"
          elif [[ ! "$rest" =~ ^[[:space:]]+#[[:space:]]*v?[0-9]+(\.[0-9]+)*([-.+][0-9A-Za-z.-]+)?[[:space:]]*$ ]]; then
            report "$file" "$number" "pinned action without a version comment (# vX.Y.Z): $reference"
          fi ;;
      esac
    elif [[ "$line" =~ ^[[:space:]]*(-[[:space:]]+)?image:[[:space:]]*([^[:space:]#]+) ]]; then
      reference=${BASH_REMATCH[2]}
      reference=${reference#[\"\']} reference=${reference%[\"\']}
      [[ "$reference" == *'${{'* || "$reference" =~ @sha256:[0-9a-f]{64}$ ]] || report "$file" "$number" "container image not pinned by digest: $reference"
    fi
  done < "$file"
done

if ((failed)); then
  echo 'Workflow pin check failed: pin actions by full commit SHA and images by digest.' >&2
  exit 1
fi
echo "Workflow pin check passed (${#files[@]} files)."
