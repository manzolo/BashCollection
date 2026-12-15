#!/usr/bin/env bash
# Emit the commands that catalog.tsv marks ci=pkg, as a JSON array.
#
# Used by the CI `discover` job to build the matrix of per-package smoke
# jobs. Also runnable locally for debugging:
#   bash .github/scripts/discover-packages.sh
#
# Output formats:
#   - stdout: compact JSON like ["mchroot","mcleaner",...,"openrouter-claude"]
#   - $GITHUB_OUTPUT (when set): appends `packages=<json>`
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
names=()
while IFS=$'\t' read -r command _; do
  names+=("$command")
done < <(bash "$REPO_ROOT/.github/scripts/check-catalog.sh" --list pkg)

if [[ ${#names[@]} -eq 0 ]]; then
  echo "Error: catalog.tsv has no ci=pkg row" >&2
  exit 1
fi

# Compose JSON array without external deps
json="["
for i in "${!names[@]}"; do
  [[ $i -gt 0 ]] && json+=","
  json+="\"${names[$i]}\""
done
json+="]"

echo "$json"

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  echo "packages=$json" >> "$GITHUB_OUTPUT"
fi
