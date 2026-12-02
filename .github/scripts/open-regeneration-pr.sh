#!/usr/bin/env bash
# Publish validated spec/client changes from a clean checkout of main.
set -euo pipefail

# Rebuild the index from the explicit allowlist, preserving working-tree edits.
git reset --quiet HEAD -- .
git add -- api/openapi.yaml phenostore/gen/
if [[ "${INCLUDE_WRAPPER_CHANGES:-false}" == "true" ]]; then
  # The workflow enables this only after Claude adaptation and validation pass.
  git add -- phenostore/ examples/ tests/ README.md
fi

tree=$(git write-tree)
if [[ -n "${VALIDATED_TREE:-}" && "$tree" != "$VALIDATED_TREE" ]]; then
  echo "SDK changes differ from the validated diff; refusing to publish." >&2
  exit 1
fi

if [[ "${1:-}" == "--check" ]]; then
  echo "tree=$tree" >> "${GITHUB_OUTPUT:?}"
  if git diff --cached --quiet; then
    echo "changed=false" >> "$GITHUB_OUTPUT"
    echo "SDK and spec already match main."
  else
    echo "changed=true" >> "$GITHUB_OUTPUT"
  fi
  exit 0
fi

: "${GH_REPO:?GH_REPO must identify the SDK repository}"
branch="sdk/regenerate"

pr_number=$(gh pr list --repo "$GH_REPO" --base main --head "$branch" \
  --state open --json number,isCrossRepository \
  --jq 'map(select(.isCrossRepository == false))[0].number // empty')

if git diff --cached --quiet; then
  echo "SDK and spec already match main."
  # Only an upstream dispatch supplies the spec needed to identify an obsolete PR.
  if [[ -n "$pr_number" && "${GITHUB_EVENT_NAME:-}" == "repository_dispatch" ]]; then
    gh pr close "$pr_number" --repo "$GH_REPO"
  fi
  exit 0
fi

metadata_dir=$(mktemp -d)
trap 'rm -rf -- "$metadata_dir"' EXIT
python3 "$(dirname "${BASH_SOURCE[0]}")/render-regeneration-pr.py" "$metadata_dir"
title=$(< "$metadata_dir/title")
body_file="$metadata_dir/body.md"

# An empty expected SHA requires a new branch; an existing SHA guards against
# overwriting a concurrent push. Only this automation's branch is replaced.
remote_sha=$(git ls-remote origin "refs/heads/$branch" | cut -f1)
git switch -C "$branch"
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git commit -m "$title"
git push --force-with-lease="refs/heads/$branch:$remote_sha" \
  origin "HEAD:refs/heads/$branch"

if [[ -n "$pr_number" ]]; then
  gh pr edit "$pr_number" --repo "$GH_REPO" --title "$title" --body-file "$body_file"
elif [[ -f "$metadata_dir/draft" ]]; then
  gh pr create --repo "$GH_REPO" --base main --head "$branch" --draft \
    --title "$title" --body-file "$body_file"
else
  gh pr create --repo "$GH_REPO" --base main --head "$branch" \
    --title "$title" --body-file "$body_file"
fi
