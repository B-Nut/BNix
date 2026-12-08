#!/usr/bin/env bash
shopt -s nullglob

declare -A grouped mount_details

pathOfInterest="${1:-/nix/store}"

# Remove trailing slashes, but keep "/" unchanged.
while [[ $pathOfInterest != / && $pathOfInterest == */ ]]; do
    pathOfInterest=${pathOfInterest%/}
done

for procdir in /proc/[0-9]*; do
    pid=${procdir##*/}
    [[ $pid =~ ^[0-9]+$ ]] || continue

    ns=$(readlink "$procdir/ns/mnt" 2>/dev/null) || ns=unknown
    comm="?"
    IFS= read -r comm < "$procdir/comm" 2>/dev/null || :

    for fdpath in "$procdir"/fd/*; do
        target=$(readlink -- "$fdpath" 2>/dev/null) || continue

        if [[ -d $pathOfInterest ]]; then
            if [[ $pathOfInterest == / ]]; then
                [[ $target == /* ]] || continue
            else
                [[ $target == "$pathOfInterest" || $target == "$pathOfInterest/"* ]] || continue
            fi
        else
            [[ $target == "$pathOfInterest" ]] || continue
        fi

        fd=${fdpath##*/}
        info="$procdir/fdinfo/$fd"
        [[ -r $info ]] || continue

        mnt_id=""
        while IFS=: read -r field value; do
            if [[ $field == mnt_id ]]; then
                mnt_id=${value//[[:space:]]/}
                break
            fi
        done < "$info"

        [[ -n $mnt_id ]] || mnt_id="unknown"
        key="$ns|$mnt_id"

        if [[ ! ${mount_details[$key]+present} ]]; then
            detail=$(awk -v id="$mnt_id" '
                $1 == id {
                    for (i = 7; i <= NF; i++) {
                        if ($i == "-") {
                            printf "device=%s root=%s mount=%s type=%s source=%s options=",
                                   $3, $4, $5, $(i+1), $(i+2)
                            for (j = i+3; j <= NF; j++)
                                printf "%s%s", (j == i+3 ? "" : " "), $j
                            print ""
                            exit
                        }
                    }
                }
            ' "$procdir/mountinfo" 2>/dev/null)

            mount_details[$key]=${detail:-"mount ID not found in this process's mountinfo"}
        fi

        grouped[$key]+="  PID=$pid FD=$fd comm=$comm path=$target"$'\n'
    done
done

if ((${#grouped[@]} == 0)); then
    printf 'No open file descriptors found under %s\n' "$pathOfInterest"
    exit 0
fi

while IFS= read -r key; do
    printf '\nnamespace/mnt_id: %s\n' "$key"
    printf '  %s\n' "${mount_details[$key]}"
    printf '%s' "${grouped[$key]}"
done < <(printf '%s\n' "${!grouped[@]}" | sort)
