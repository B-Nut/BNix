#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 5 ]]; then
  echo "Usage: $0 <project-url> <upstream-url> <upstream-branch> <project-dir> <upstream-work-dir>" >&2
  exit 2
fi

project_url=$1
upstream_url=$2
upstream_branch=$3
project_dir=$4
work_dir=$5
commit_message=${SETUP_COMMIT_MESSAGE:-"Import project adaptations for upstream"}

# Clone the project if the user hasn't checked it out.
if [[ ! -e "$project_dir" ]]; then
  mkdir -p "$(dirname "$project_dir")"
  git clone "$project_url" "$project_dir"
elif git -C "$project_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  :
elif [[ -d "$project_dir" ]] &&
     [[ -z "$(find "$project_dir" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
  git clone "$project_url" "$project_dir"
else
  echo "Project path exists but is not an empty directory or Git checkout: $project_dir" >&2
  exit 1
fi

project_dir=$(cd "$project_dir" && pwd)
project_root=$(git -C "$project_dir" rev-parse --show-toplevel)
project_root=$(cd "$project_root" && pwd)

if [[ "$project_root" != "$project_dir" ]]; then
  echo "Pass the project repository root as <project-dir>." >&2
  exit 1
fi

paths_file="$project_dir/upstream-sparse-paths.txt"
revision_file="$project_dir/modified-revision.txt"

[[ -f "$paths_file" ]] || { echo "Missing $paths_file" >&2; exit 1; }
[[ -f "$revision_file" ]] || { echo "Missing $revision_file" >&2; exit 1; }

# Parse the path list. This setup script expects exact file paths, not globs.
paths=()
while IFS= read -r path || [[ -n "$path" ]]; do
  case "$path" in
    ''|\#*) continue ;;
    \!*|*\**|*\?*|*\[*|*/)
      echo "Expected literal file paths, not globs, exclusions, or directories: $path" >&2
      exit 1
      ;;
  esac

  path=${path#/}
  case "/$path/" in
    */../*)
      echo "Path must not traverse outside the repository: $path" >&2
      exit 1
      ;;
  esac

  paths+=("$path")
done < "$paths_file"

[[ ${#paths[@]} -gt 0 ]] || { echo "No file paths found in $paths_file" >&2; exit 1; }

# Do not copy an uncommitted or untracked version of a selected project file.
if [[ -n "$(git -C "$project_dir" status --porcelain --untracked-files=all -- "${paths[@]}")" ]]; then
  echo "Selected project files have uncommitted changes. Commit or otherwise resolve them first." >&2
  git -C "$project_dir" status --short -- "${paths[@]}"
  exit 1
fi

mapfile -t revisions < "$revision_file"
if [[ ${#revisions[@]} -ne 1 ||
      ! ${revisions[0]} =~ ^([0-9a-fA-F]{40}|[0-9a-fA-F]{64})$ ]]; then
  echo "$revision_file must contain exactly one full commit hash." >&2
  exit 1
fi
base=${revisions[0]}

# Setup is intentionally non-destructive: don't reuse or overwrite a work directory.
if [[ -e "$work_dir" ]]; then
  echo "Upstream-work path already exists; refusing to overwrite it: $work_dir" >&2
  exit 1
fi

mkdir -p "$(dirname "$work_dir")"
work_parent=$(cd "$(dirname "$work_dir")" && pwd)
work_dir="$work_parent/$(basename "$work_dir")"

case "$work_dir/" in
  "$project_dir/"*)
    echo "Keep upstream-work outside the project checkout; use a sibling directory." >&2
    exit 1
    ;;
esac

# Preflight space: allow roughly 3 GiB for the upstream checkout.
free_kb=$(df -Pk "$work_parent" | awk 'END {print $4}')
if [[ ! "$free_kb" =~ ^[0-9]+$ ]] || (( free_kb < 3 * 1024 * 1024 )); then
  echo "Need about 3 GiB free in $work_parent before creating upstream-work." >&2
  exit 1
fi

echo "Cloning sparse upstream workspace..."
git clone --filter=blob:none --no-checkout --branch "$upstream_branch" \
  "$upstream_url" "$work_dir"

git -C "$work_dir" sparse-checkout init --no-cone
git -C "$work_dir" sparse-checkout set --no-cone --stdin < "$paths_file"

if ! git -C "$work_dir" cat-file -e "$base^{commit}" 2>/dev/null; then
  echo "Baseline commit $base is not available in the upstream checkout." >&2
  exit 1
fi

if ! git -C "$work_dir" merge-base --is-ancestor "$base" "origin/$upstream_branch"; then
  echo "Baseline $base is not an ancestor of origin/$upstream_branch." >&2
  echo "Check the recorded revision and upstream branch." >&2
  exit 1
fi

# Start the adaptation branch exactly at the recorded upstream baseline.
git -C "$work_dir" switch --detach "$base"
git -C "$work_dir" switch --create adaptation

# Copy the committed project versions of the selected files into upstream-work.
for path in "${paths[@]}"; do
  source_file="$project_dir/$path"
  target_file="$work_dir/$path"

  if [[ ! -f "$source_file" && ! -L "$source_file" ]]; then
    echo "Selected project file is missing: $source_file" >&2
    exit 1
  fi

  mkdir -p "$(dirname "$target_file")"
  rm -f "$target_file"
  cp -pP "$source_file" "$target_file"
done

git -C "$work_dir" add -- "${paths[@]}"

if git -C "$work_dir" diff --cached --quiet; then
  echo "Selected files already match the upstream baseline; no setup commit needed."
else
  git -C "$work_dir" commit -m "$commit_message"
fi

echo
echo "Upstream workspace ready: $work_dir"
echo "Adaptation branch: adaptation"
echo "Baseline revision: $base"
echo "Seed commit: $(git -C "$work_dir" rev-parse HEAD)"

