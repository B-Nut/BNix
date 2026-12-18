#!/usr/bin/env bash
set -euo pipefail

# Probe expected May/November release channels, newest first.
year=$(date +%Y)
month=$((10#$(date +%m)))

if ((month >= 11)); then
  cycle_month=11
elif ((month >= 5)); then
  cycle_month=5
else
  year=$((year - 1))
  cycle_month=11
fi

releases=()
for ((attempt = 0; attempt < 10 && ${#releases[@]} < 3; attempt++)); do
  version=$(printf '%02d.%02d' "$((year % 100))" "$cycle_month")
  url="https://channels.nixos.org/nixos-${version}"

  # HEAD checks whether this exact channel URL responds, without downloading it.
  if curl --silent --show-error --fail --location --head \
      --max-time 10 "$url" >/dev/null 2>&1; then
    releases+=("$version")
  fi

  if ((cycle_month == 11)); then
    cycle_month=5
  else
    cycle_month=11
    year=$((year - 1))
  fi
done

if ((${#releases[@]} == 0)); then
  echo "Could not find any responding numbered NixOS release channels." >&2
  exit 1
fi

index_url="https://channels.nixos.org/"

current_url=$(sudo nix-channel --list |
  awk '$1 == "nixos" { print $2; exit }')

if [[ -z "$current_url" ]]; then
  echo "Could not find the current nixos channel." >&2
  exit 1
fi

current_name=${current_url%/}
current_name=${current_name##*/}

current_version=
if [[ "$current_name" =~ ^nixos-([0-9]{2}\.[0-9]{2})$ ]]; then
  current_version=${BASH_REMATCH[1]}
fi

newest=${releases[0]}
has_upgrade=false
if [[ -n "$current_version" ]]; then
  current_num=${current_version/./}
  newest_num=${newest/./}
  ((10#$newest_num > 10#$current_num)) && has_upgrade=true
fi

echo "Available channels:"
shown=("${releases[@]}")

if [[ -n "$current_version" ]] &&
   ! printf '%s\n' "${shown[@]}" | grep -Fxq -- "$current_version"; then
  shown+=("$current_version")
fi

for version in "${shown[@]}"; do
  marker=""
  [[ "$version" == "$current_version" ]] && marker=" * current"
  printf '  %s  %s%s\n' "$version" "${index_url}nixos-${version}" "$marker"
done

if [[ "$current_name" == "nixos-unstable" ]]; then
  printf '  unstable  %s  * current\n' "${index_url}nixos-unstable"
else
  printf '  unstable  %s\n' "${index_url}nixos-unstable"
fi

echo
if $has_upgrade; then
  read -r -p "Select a version number ('yy.mm'), 'unstable', or 'y' to upgrade to $newest: " choice
else
  read -r -p "Select a version number ('yy.mm') or 'unstable': " choice
fi

case "$choice" in
  y|Y)
    if ! $has_upgrade; then
      echo "There is no newer stable release to upgrade to." >&2
      exit 1
    fi
    choice=$newest
    ;;
  unstable)
    ;;
  *)
    if [[ ! "$choice" =~ ^[0-9]{2}\.[0-9]{2}$ ]] ||
       ! printf '%s\n' "${releases[@]}" | grep -Fxq -- "$choice"; then
      echo "Invalid selection: $choice" >&2
      exit 1
    fi
    ;;
esac

channel_url="https://channels.nixos.org/nixos-${choice}"
echo "Switching nixos channel to $channel_url"

sudo nix-channel --remove nixos
sudo nix-channel --add "$channel_url" nixos
sudo nix-channel --update
