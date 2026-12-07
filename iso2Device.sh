#!/usr/bin/env bash
set -euo pipefail

verify=0
partition=""

usage() {
  echo "Usage: $0 [-v] [--partition nixos|boot] /path/to/image.iso"
}

while (($#)); do
  case "$1" in
    -v|--verify)
      verify=1
      shift
      ;;
    -p|--partition)
      (($# >= 2)) || { usage >&2; exit 2; }
      partition=$2
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      break
      ;;
    -*)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      break
      ;;
  esac
done

[[ $# -eq 1 ]] || { usage >&2; exit 2; }
[[ -z "$partition" || "$partition" == "nixos" || "$partition" == "boot" ]] || {
  echo "--partition must be nixos or boot." >&2
  exit 2
}

iso=$1
[[ -f "$iso" ]] || { echo "ISO not found: $iso" >&2; exit 1; }

loop=$(sudo losetup --find --show --partscan "$iso")
cleanup() { sudo losetup -d "$loop" 2>/dev/null || true; }
trap cleanup EXIT

src_nixos="${loop}p1"
src_boot="${loop}p2"
for src in "$src_nixos" "$src_boot"; do
  [[ -b "$src" ]] || { echo "ISO partition not found: $src" >&2; exit 1; }
done

printf 'Reference ISO attached as loop device %s\n' "$loop"

target_disk=""
target_nixos=""
target_boot=""

shopt -s nullglob
for disk in /dev/sd[a-z]; do
  [[ -b "$disk" ]] || continue

  mapfile -t parts < <(lsblk -lnpo NAME,TYPE "$disk" |
    awk '$2 == "part" {print $1}')

  nixos_matches=()
  boot_matches=()

  for part in "${parts[@]}"; do
    label=$(lsblk -dnro LABEL "$part")
    label_upper=${label^^}
    [[ "$label_upper" == NIXOS* ]] && nixos_matches+=("$part")
    [[ "$label_upper" == *EFIBOOT* ]] && boot_matches+=("$part")
  done

  [[ ${#nixos_matches[@]} -eq 1 && ${#boot_matches[@]} -eq 1 ]] || continue
  target_disk=$disk
  target_nixos=${nixos_matches[0]}
  target_boot=${boot_matches[0]}
  break
done

[[ -n "$target_disk" ]] || {
  echo "No /dev/sdX disk found with exactly one NIXOS* and one *EFIBOOT* partition." >&2
  exit 1
}

printf 'Selected disk: %s\nnixos -> %s\nboot -> %s\n' \
  "$target_disk" "$target_nixos" "$target_boot"

if [[ -n "$partition" ]]; then
  check_names=("$partition")
else
  check_names=(nixos boot)
fi

# Check only the partitions this run may verify or write.
for name in "${check_names[@]}"; do
  if [[ "$name" == nixos ]]; then
    src=$src_nixos
    dst=$target_nixos
  else
    src=$src_boot
    dst=$target_boot
  fi

  if findmnt -rn -S "$dst" >/dev/null; then
    echo "Target $dst is mounted; unmount it before proceeding." >&2
    exit 1
  fi

  src_size=$(sudo blockdev --getsize64 "$src")
  dst_size=$(sudo blockdev --getsize64 "$dst")
  (( src_size <= dst_size )) || {
    echo "Source $src is larger than target $dst; refusing." >&2
    exit 1
  }
done

mismatches=()
if (( verify )); then
  for name in "${check_names[@]}"; do
    if [[ "$name" == nixos ]]; then
      src=$src_nixos
      dst=$target_nixos
    else
      src=$src_boot
      dst=$target_boot
    fi

    size=$(sudo blockdev --getsize64 "$src")
    printf 'Verifying ISO partition %s (%s) against %s (%s bytes)...\n' \
      "$name" "$src" "$dst" "$size"

    if sudo cmp -n "$size" "$src" "$dst"; then
      echo "Match: $name"
    else
      echo "Mismatch: $name"
      mismatches+=("$name")
    fi
  done

  if ((${#mismatches[@]} == 0)); then
    echo "All checked partition(s) match; nothing to copy."
    exit 0
  fi

  printf 'Mismatching partition(s): %s\n' "${mismatches[*]}"
  read -r -p "Copy the mismatching partition(s)? [y/N] " answer
  [[ "$answer" == "y" || "$answer" == "Y" ]] || {
    echo "Cancelled."
    exit 0
  }

  to_copy=("${mismatches[@]}")
else
  if [[ -n "$partition" ]]; then
    to_copy=("$partition")
  else
    to_copy=(boot nixos)
  fi
fi

printf 'Partitions to write: %s\n' "${to_copy[*]}"
read -r -p "This overwrites data on $target_disk. Type '$target_disk' to continue: " answer
[[ "$answer" == "$target_disk" ]] || {
  echo "Cancelled."
  exit 1
}

# Write boot first, even if nixos was listed first.
for name in boot nixos; do
  should_copy=0
  for item in "${to_copy[@]}"; do
    [[ "$item" == "$name" ]] && should_copy=1
  done
  (( should_copy )) || continue

  if [[ "$name" == boot ]]; then
    src=$src_boot
    dst=$target_boot
  else
    src=$src_nixos
    dst=$target_nixos
  fi

  echo "Copying $name: $src -> $dst"
  sudo dd if="$src" of="$dst" bs=4M status=progress conv=fsync
done

echo "Copy complete."
