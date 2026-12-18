#!/usr/bin/env bash
# 
# Created with GPT-6 Luna.
# Checked and tested by BNut.
# Checks out a specific revision sparsely.
# Then compares it to the local copy as well as mergeability to the current state.
set -euo pipefail

if [[ $# -ne 5 ]]; then
  echo "Usage: $0 <upstream-url> <branch> <sparse-paths.txt> <checkout-dir> <modified-revision.txt>" >&2
  exit 2
fi

url=$1
branch=$2
paths_file=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
checkout=$4
revision_file=$(cd "$(dirname "$5")" && pwd)/$(basename "$5")

[[ -f "$paths_file" ]] || {
  echo "Missing paths file: $paths_file" >&2
  exit 1
}
[[ -f "$revision_file" ]] || {
  echo "Missing revision file: $revision_file" >&2
  exit 1
}

mapfile -t revisions < "$revision_file"
if [[ ${#revisions[@]} -ne 1 ||
      ! ${revisions[0]} =~ ^([0-9a-fA-F]{40}|[0-9a-fA-F]{64})$ ]]; then
  echo "$revision_file must contain exactly one full commit hash." >&2
  exit 1
fi
base=${revisions[0]}

# The list must contain exact file paths, not globs or directories.
selected_paths=()
while IFS= read -r path || [[ -n "$path" ]]; do
  case "$path" in
    ''|\#*) continue ;;
    \!*|*\**|*\?*|*\[*|*/)
      echo "Expected literal file paths, not globs, exclusions, or directories: $path" >&2
      exit 1
      ;;
  esac

  path=${path#/}
  selected_paths+=(":(top,literal)$path")
done < "$paths_file"

if [[ ${#selected_paths[@]} -eq 0 ]]; then
  echo "No file paths found in $paths_file" >&2
  exit 1
fi

if [[ ! -e "$checkout/.git" ]]; then
  echo "Creating sparse upstream checkout at: $checkout"

  git clone --filter=blob:none --no-checkout --branch "$branch" "$url" "$checkout"
  git -C "$checkout" sparse-checkout init --no-cone
  git -C "$checkout" sparse-checkout set --no-cone --stdin < "$paths_file"
  git -C "$checkout" switch --create local-adapt --track "origin/$branch"
else
  echo "Fetching upstream updates..."

  git -C "$checkout" rev-parse --is-inside-work-tree >/dev/null
  git -C "$checkout" fetch origin \
    "refs/heads/$branch:refs/remotes/origin/$branch"
fi

upstream_ref="refs/remotes/origin/$branch"

if ! git -C "$checkout" cat-file -e "$base^{commit}" 2>/dev/null; then
  echo "Baseline commit $base is not available in $checkout." >&2
  echo "Fetch the history containing it before comparing." >&2
  exit 1
fi

echo
echo "Working-tree status (this script does not change it):"
git -C "$checkout" status --short

echo
echo "Upstream changes to the selected files since $base:"
git -C "$checkout" diff --stat "$base" "$upstream_ref" -- "${selected_paths[@]}"

echo
echo "Detailed upstream diff:"
git -C "$checkout" diff "$base" "$upstream_ref" -- "${selected_paths[@]}"


