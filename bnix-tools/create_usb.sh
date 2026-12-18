#!/usr/bin/env bash
set -Eeuo pipefail

die() { echo "Error: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "Missing command: $1"; }

[[ $# == 1 ]] || die "Usage: $0 /path/to/image.iso"
iso=$(realpath -- "$1")
[[ -f "$iso" ]] || die "ISO not found: $iso"

for cmd in losetup lsblk blockdev sfdisk partprobe udevadm dd findmnt; do
  need "$cmd"
done

# Exact layout from your working partition table.
p1_start=2048
p1_size=19531776
p2_start=19533824
p2_size=38912

loop=""
cleanup() {
  [[ -z "$loop" ]] || sudo losetup -d "$loop" 2>/dev/null || true
}
trap cleanup EXIT

loop=$(sudo losetup --find --show --read-only --partscan "$iso")
src1="${loop}p1"
src2="${loop}p2"
[[ -b "$src1" && -b "$src2" ]] || die "ISO must expose partitions 1 and 2."

src1_size=$(sudo blockdev --getsize64 "$src1")
src2_size=$(sudo blockdev --getsize64 "$src2")
(( src1_size <= p1_size * 512 )) || die "ISO partition 1 exceeds the target partition size."
(( src2_size <= p2_size * 512 )) || die "ISO partition 2 exceeds the target partition size."

# List removable whole disks; select explicitly rather than guessing.
candidates=()
while read -r name type rm; do
  [[ "$type" == disk && "$rm" == 1 ]] && candidates+=("$name")
done < <(lsblk -dnpo NAME,TYPE,RM)

((${#candidates[@]})) || die "No removable disks found."

echo "Removable disks:"
for i in "${!candidates[@]}"; do
  d=${candidates[$i]}
  printf '  %d) %s  %s  %s\n' "$((i + 1))" "$d" \
    "$(lsblk -dnro SIZE "$d")" "$(lsblk -dnro MODEL "$d")"
done

read -r -p "Choose the disk number: " choice
[[ "$choice" =~ ^[0-9]+$ ]] &&
  ((choice >= 1 && choice <= ${#candidates[@]})) ||
  die "Invalid selection."

disk=${candidates[$((choice - 1))]}
disk_sectors=$(sudo blockdev --getsz "$disk")
(( disk_sectors > p2_start + p2_size )) || die "$disk is too small."

# Refuse to overwrite mounted partitions.
while read -r part; do
  [[ -b "$part" ]] || continue
  findmnt -rn -S "$part" >/dev/null && die "Unmount $part before proceeding."
done < <(lsblk -lnpo NAME "$disk" | tail -n +2)

echo
echo "Selected: $disk ($(lsblk -dnro MODEL,SIZE "$disk"))"
echo "This erases its partition table and overwrites its first two partitions."
read -r -p "Type '$disk' to continue: " confirm
[[ "$confirm" == "$disk" ]] || die "Cancelled."

echo "Creating the DOS partition table..."
sudo sfdisk --wipe always "$disk" <<EOF
label: dos
unit: sectors

start=$p1_start, size=$p1_size, type=83, bootable
start=$p2_start, size=$p2_size, type=ef
EOF

sudo partprobe "$disk" || true
sudo udevadm settle

# Find partition device names without assuming /dev/sdX naming.
p1=$(lsblk -lnpo NAME,PARTN "$disk" | awk '$2 == 1 {print $1}')
p2=$(lsblk -lnpo NAME,PARTN "$disk" | awk '$2 == 2 {print $1}')
[[ -b "$p1" && -b "$p2" ]] || die "Could not find the new partition devices."

# Copy only after checking the actual device sizes.
(( src1_size <= $(sudo blockdev --getsize64 "$p1") )) || die "$p1 is too small."
(( src2_size <= $(sudo blockdev --getsize64 "$p2") )) || die "$p2 is too small."

echo "Copying the NixOS ISO partition..."
sudo dd if="$src1" of="$p1" bs=4M status=progress conv=fsync

echo "Copying the EFI partition..."
sudo dd if="$src2" of="$p2" bs=4M status=progress conv=fsync

echo "Copying boot code while preserving the partition table..."
sudo dd if="$iso" of="$disk" bs=440 count=1 conv=notrunc,fsync status=none

sync
echo "Done. The remaining space is unpartitioned."
