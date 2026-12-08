#!/bin/sh
set -eu

SRC=/nix/store
IMAGE=/iso/nix-store.squashfs
RAM_IMAGE=/run/nix-store.squashfs
MNT=/run/nix-store-squashfs
HEADROOM=$((5 * 1024 * 1024 * 1024))

if [ "$(id -u)" -ne 0 ]; then
    echo "Run as root." >&2
    exit 1
fi

if [ "$(findmnt -T /run -n -o FSTYPE)" != tmpfs ]; then
    echo "/run is not tmpfs; refusing to copy." >&2
    exit 1
fi

if [ ! -r "$IMAGE" ]; then
    echo "Cannot read $IMAGE" >&2
    exit 1
fi

if [ -e "$RAM_IMAGE" ] || [ -e "$MNT" ]; then
    echo "RAM image or mount directory already exists; refusing to overwrite." >&2
    exit 1
fi

NEEDED=$(stat -c %s "$IMAGE")
AVAILABLE=$(df -B1 --output=avail /run | tail -n 1 | tr -d ' ')

if [ "$AVAILABLE" -lt "$((NEEDED + HEADROOM))" ]; then
    echo "Not enough free space in /run (image size plus 5 GiB headroom)." >&2
    echo "Image: $NEEDED bytes; available: $AVAILABLE bytes." >&2
    exit 1
fi

LOOP=
MOUNTED=0
BOUND=0
SUCCESS=0

cleanup() {
    if [ "$SUCCESS" -eq 1 ]; then
        return
    fi
    if [ "$BOUND" -eq 1 ]; then
        umount "$SRC" 2>/dev/null || :
    fi
    if [ "$MOUNTED" -eq 1 ]; then
        umount "$MNT" 2>/dev/null || :
    fi
    if [ -n "$LOOP" ]; then
        losetup -d "$LOOP" 2>/dev/null || :
    fi
    rm -f "$RAM_IMAGE"
    rmdir "$MNT" 2>/dev/null || :
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

cp -- "$IMAGE" "$RAM_IMAGE"
mkdir "$MNT"

LOOP=$(losetup --find --show --read-only "$RAM_IMAGE")
mount -t squashfs -o ro "$LOOP" "$MNT"
MOUNTED=1

mount --bind "$MNT" "$SRC"
BOUND=1

SUCCESS=1
trap - EXIT HUP INT TERM

echo "RAM-backed SquashFS is now mounted over $SRC"
findmnt -T "$SRC"
echo "Image: $RAM_IMAGE"
echo "Loop device: $LOOP"
echo "To reveal the previous /nix/store mount again: umount $SRC"
echo "Then unmount and detach the RAM SquashFS when no longer needed:"
echo "  umount $MNT && losetup -d $LOOP"
echo "Finally remove the copied image and mount directory:"
echo "  rm -f $RAM_IMAGE && rmdir $MNT"
