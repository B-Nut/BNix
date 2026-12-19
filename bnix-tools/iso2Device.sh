#!/usr/bin/env bash
# Created under guidance with AI (GPT-6 Luna).
# The goal is to write a NixOS ISO to a device with trailing partitions.
#
# It does the following:
# 1. Makes sure the given ISO has only the expected partitions.
# 2. Finds a device with either the expected partitions as well or enough space before partition 3 or 4 starts.
# 3. Gives real device information and informs about the copy operation.
# 4. The user then has to type the device path before the copy operation starts.
#
# The copy operation itself can then run relatively safely:
# 1. Backs up the MBR table for entry 3 and 4.
# 2. Writes the ISO verbatim with BIOS bootloader.
# 3. Restores the backed up MBR table entries.
#
# Known issue: My tests showed LUKS partitions being successfully restored, however a reboot gave me a decryption error.
# Retrying and completely disconnecting the device in between works, but the source of this issue is still not known.
#
set -Eeuo pipefail
export LC_ALL=C

die() { echo "Error: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "Missing command: $1"; }

if (( EUID != 0 )); then
  need sudo
  script_path=$(realpath -- "$0") || die "Could not resolve script path."
  exec sudo -- "$script_path" "$@"
fi

validate=0
if [[ ${1-} == --validate ]]; then
  validate=1
  shift
fi

[[ $# == 1 ]] || die "Usage: $0 [--validate] /path/to/image.iso"
iso=$(realpath -- "$1")
[[ -f "$iso" ]] || die "ISO not found: $iso"

for cmd in realpath stat losetup lsblk blockdev \
           partprobe udevadm dd findmnt swapon cmp mktemp awk; do
  need "$cmd"
done

iso_bytes=$(stat -c %s -- "$iso")
(( iso_bytes >= 512 )) || die "ISO is smaller than one MBR sector."
iso_sectors=$(((iso_bytes + 511) / 512))

# Output: MBR slot, start sector, size in sectors, type byte, boot byte.
mbr_entries() {
  local input=$1 sig
  local -a b
  local slot off start size type boot

  sig=$(od -An -tx1 -j510 -N2 -- "$input" | tr -d ' \n')
  [[ "${sig,,}" == 55aa ]] || {
    echo "$input has no valid MBR signature" >&2
    return 1
  }

  read -r -a b <<<"$(od -An -v -tu1 -j446 -N64 -- "$input" | tr '\n' ' ')"
  ((${#b[@]} == 64)) || {
    echo "Could not read all MBR entries from $input" >&2
    return 1
  }

  for ((slot = 1; slot <= 4; slot++)); do
    off=$(((slot - 1) * 16))
    boot=${b[off]}
    type=${b[off + 4]}
    start=$(( b[off + 8] |
              (b[off + 9] << 8) |
              (b[off + 10] << 16) |
              (b[off + 11] << 24) ))
    size=$(( b[off + 12] |
             (b[off + 13] << 8) |
             (b[off + 14] << 16) |
             (b[off + 15] << 24) ))

    printf '%d %d %d %d %d\n' "$slot" "$start" "$size" "$type" "$boot"
  done
}

label_is_nixos() {
  [[ "${1^^}" == NIXOS* ]]
}
label_is_efiboot() {
  [[ "${1^^}" == *EFIBOOT* ]]
}

loop=""
cleanup() {
  [[ -z "$loop" ]] || losetup -d "$loop" 2>/dev/null || true
}
trap cleanup EXIT

# Inspect the ISO and its partitions.
loop=$(losetup --find --show --read-only --partscan "$iso")
udevadm settle
[[ -b "$loop" ]] || die "Could not attach the ISO for inspection."

mapfile -t iso_parts < <(
  lsblk -lnpo NAME,TYPE "$loop" | awk '$2 == "part" {print $1}'
)
((${#iso_parts[@]} == 2)) ||
  die "ISO must expose exactly two partitions; found ${#iso_parts[@]}."

src_p1=$(lsblk -lnpo NAME,PARTN "$loop" | awk '$2 == 1 {print $1}')
src_p2=$(lsblk -lnpo NAME,PARTN "$loop" | awk '$2 == 2 {print $1}')
[[ -b "$src_p1" && -b "$src_p2" ]] ||
  die "ISO must expose partitions 1 and 2."

iso_label1=$(lsblk -dnro LABEL "$src_p1")
iso_label2=$(lsblk -dnro LABEL "$src_p2")
label_is_nixos "$iso_label1" ||
  die "ISO partition 1 label '$iso_label1' does not match NIXOS*."
label_is_efiboot "$iso_label2" ||
  die "ISO partition 2 label '$iso_label2' does not match *EFIBOOT*."

mapfile -t iso_entries < <(mbr_entries "$loop") ||
  die "Could not read the ISO MBR."

# Slots 3 and 4 must be entirely empty; those are the entries restored
# from the target disk after writing the ISO.
for line in "${iso_entries[@]}"; do
  read -r slot start size type boot <<<"$line"
  if (( slot == 3 || slot == 4 )); then
    (( start == 0 && size == 0 && type == 0 && boot == 0 )) ||
      die "ISO uses MBR slot $slot, which conflicts with preserving target slots 3 and 4."
  fi
done

echo "ISO: $iso"
echo "ISO size: $iso_bytes bytes ($iso_sectors 512-byte sectors)"
echo "ISO partitions:"
lsblk -o NAME,PARTN,SIZE,START,LABEL,FSTYPE "$loop"

# Select the first /dev/sdX disk that qualifies.
# It must either have matching partition 1/2 labels OR have adequate
# leading space. Any existing partition 3/4 must be beyond the ISO write.
disk=""
p3_start=0; p3_size=0; p3_type=0
p4_start=0; p4_size=0; p4_type=0
selection_reason=""

shopt -s nullglob
for candidate in /dev/sd[a-z]; do
  [[ -b "$candidate" ]] || continue
  [[ "$(lsblk -dnro TYPE "$candidate")" == disk ]] || continue
  [[ "$(lsblk -dnro PTTYPE "$candidate")" == dos ]] || continue
  [[ "$(blockdev --getss "$candidate")" == 512 ]] || continue

  entries=$(mbr_entries "$candidate" 2>/dev/null) || continue
  s3=0; z3=0; t3=0; s4=0; z4=0; t4=0
  read -r _ s3 z3 t3 _ < <(awk '$1 == 3 {print $1,$2,$3,$4,$5}' <<<"$entries")
  read -r _ s4 z4 t4 _ < <(awk '$1 == 4 {print $1,$2,$3,$4,$5}' <<<"$entries")

  sectors=$(blockdev --getsz "$candidate")
  (( s3 + z3 <= sectors && s4 + z4 <= sectors )) || continue
  if (( t3 != 0 && t4 != 0 )); then
    (( s3 + z3 <= s4 || s4 + z4 <= s3 )) || continue
  fi

  # A present preserved partition must not overlap the write range and
  # must be exposed by the kernel with the same start and size.
  safe_space=1
  for n in 3 4; do
    if (( n == 3 )); then start=$s3; size=$z3; type=$t3
    else start=$s4; size=$z4; type=$t4
    fi
    (( type == 0 )) && continue

    (( start > 0 && size > 0 && start >= iso_sectors )) || {
      safe_space=0
      break
    }

    part=$(lsblk -lnpo NAME,PARTN "$candidate" | awk -v n="$n" '$2 == n {print $1}')
    [[ -b "$part" ]] || { safe_space=0; break; }
    [[ "$(lsblk -dnro START "$part")" == "$start" ]] || { safe_space=0; break; }
    [[ "$(blockdev --getsz "$part")" == "$size" ]] || { safe_space=0; break; }
  done
  (( safe_space )) || continue

  p1=$(lsblk -lnpo NAME,PARTN "$candidate" | awk '$2 == 1 {print $1}')
  p2=$(lsblk -lnpo NAME,PARTN "$candidate" | awk '$2 == 2 {print $1}')
  target_label1=""
  target_label2=""
  [[ -n "$p1" ]] && target_label1=$(lsblk -dnro LABEL "$p1")
  [[ -n "$p2" ]] && target_label2=$(lsblk -dnro LABEL "$p2")

  labels_match=0
  if label_is_nixos "$target_label1" && label_is_efiboot "$target_label2"; then
    labels_match=1
  fi

  # Either matching labels or verified leading space is sufficient.
  # safe_space above protects any existing partitions 3 and 4 in both cases.
  if (( labels_match )); then
    disk=$candidate
    selection_reason="partition 1/2 labels match the ISO"
  elif (( safe_space )); then
    disk=$candidate
    selection_reason="enough leading space; existing partitions 3/4 are clear of the write range"
  fi

  if [[ -n "$disk" ]]; then
    p3_start=$s3; p3_size=$z3; p3_type=$t3
    p4_start=$s4; p4_size=$z4; p4_type=$t4
    break
  fi
done
shopt -u nullglob

[[ -n "$disk" ]] || die "No suitable /dev/sdX disk found."

disk_bytes=$(blockdev --getsize64 "$disk")
(( iso_bytes <= disk_bytes )) || die "ISO is larger than the selected disk."

# Refuse if any target partition is mounted or active as swap.
while read -r part; do
  [[ -b "$part" ]] || continue
  findmnt -rn -S "$part" >/dev/null && die "Unmount $part first."
  if swapon --noheadings --raw --show=NAME | grep -Fxq "$part"; then
    die "Disable swap on $part first."
  fi
done < <(lsblk -lnpo NAME "$disk" | tail -n +2)

echo
echo "First suitable device: $disk"
echo "Selection reason: $selection_reason"
echo "Existing device layout:"
lsblk -o NAME,PARTN,SIZE,START,LABEL,FSTYPE "$disk"

if (( validate )); then
  echo "Checking ISO bytes on $disk (ignoring preserved MBR entries 3 and 4)..."

  if cmp -s -n 478 "$iso" "$disk" &&
     cmp -s -i 510:510 -n "$((iso_bytes - 510))" "$iso" "$disk"; then
    echo "ISO matches the device; MBR entries 3 and 4 are preserved."
    exit 0
  fi

  echo "ISO does not match the device; continuing to the write confirmation."
fi

echo
echo "Planned operation:"
echo "  • Write the ISO's first $iso_bytes bytes to $disk, including its boot bytes and partitions 1/2."
echo "  • Restore the original MBR entries for slots 3 and 4."
if (( p3_type != 0 )); then
  echo "  • Preserve partition 3 entry/data; it starts at sector $p3_start."
else
  echo "  • Partition 3 does not exist; its MBR slot will remain empty."
fi
if (( p4_type != 0 )); then
  echo "  • Preserve partition 4 entry/data; it starts at sector $p4_start."
else
  echo "  • Partition 4 does not exist; its MBR slot will remain empty."
fi
echo "  • Existing data in the ISO write range will be overwritten."
echo

backup_dir=$(mktemp -d /var/tmp/iso-write-backup.XXXXXX)
chmod 700 "$backup_dir"
echo "Backup directory: $backup_dir"
dd if="$disk" of="$backup_dir/mbr-sector0.bin" bs=512 count=1 status=none
dd if="$disk" of="$backup_dir/partition-entries-3-4.bin" \
  bs=1 skip=478 count=32 status=none
[[ $(stat -c %s "$backup_dir/partition-entries-3-4.bin") == 32 ]] ||
  die "Could not back up MBR entries 3 and 4."

read -r -p "Type '$disk' to confirm and write: " confirm
[[ "$confirm" == "$disk" ]] || die "Cancelled."

dd if="$iso" of="$disk" bs=4M iflag=fullblock conv=fsync status=progress
dd if="$backup_dir/partition-entries-3-4.bin" of="$disk" \
  bs=1 seek=478 conv=notrunc,fsync status=none
sync

# Verify the restored entries, then verify ISO bytes except those entries.
check=$(mktemp)
dd if="$disk" of="$check" bs=1 skip=478 count=32 status=none
cmp -s "$backup_dir/partition-entries-3-4.bin" "$check" ||
  die "Restoration of MBR entries 3 and 4 failed."
rm -f "$check"

cmp -n 478 "$iso" "$disk" ||
  die "ISO verification failed before MBR entries 3 and 4."
tail_bytes=$((iso_bytes - 510))
if (( tail_bytes > 0 )); then
  cmp -i 510:510 -n "$tail_bytes" "$iso" "$disk" ||
    die "ISO verification failed after MBR entries 3 and 4."
fi

# Ask the kernel to reread the on-disk partition table.
sync
blockdev --flushbufs "$disk"

if ! blockdev --rereadpt "$disk"; then
  echo "Warning: kernel partition-table reread failed; trying partprobe." >&2
fi
if ! partprobe "$disk"; then
  echo "Warning: partprobe could not update the kernel partition table." >&2
fi

# Wait briefly for udev to create/update partition devices.
for ((attempt = 1; attempt <= 10; attempt++)); do
  udevadm settle
  if lsblk -lnpo PARTN "$disk" |
       awk '$1 == 1 {p1=1} $1 == 2 {p2=1} END {exit !(p1 && p2)}'; then
    break
  fi
  sleep 1
done

echo "Partition devices currently visible to the OS:"
lsblk -o NAME,PARTN,SIZE,START,LABEL,FSTYPE "$disk"

if ! lsblk -lnpo PARTN "$disk" |
     awk '$1 == 1 {p1=1} $1 == 2 {p2=1} END {exit !(p1 && p2)}'; then
  echo "Warning: the OS still does not show both ISO partitions." >&2
  echo "The on-disk write may be complete, but the kernel has not refreshed its view." >&2
  echo "Do not write again; disconnect and reconnect the device, then inspect it." >&2
fi

echo "Done. ISO verified; existing MBR entries 3 and 4 restored."
echo "Backup files are in: $backup_dir"
