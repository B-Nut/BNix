#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  echo "Usage: $0 --push LocalPath RemotePath SyncName [GPG_KEY_MAIL]" >&2
  echo "       $0 --pull LocalPath RemotePath SyncName [GPG_KEY_MAIL]" >&2
  exit 2
}

[[ $# -ge 1 ]] || usage
action=$1

case "$action" in
  --push)
    [[ $# -eq 4 || $# -eq 5 ]] || usage
    ;;
  --pull)
    [[ $# -eq 4 || $# -eq 5 ]] || usage
    ;;
  *)
    usage
    ;;
esac

local_path=$2
remote_path=$3
sync_name=$4

if [[ $# -eq 5 ]]; then
  gpg_key_mail=$5
else
  : "${GPG_SYNC_NOTE:?Set GPG_SYNC_NOTE or pass GPG_KEY_MAIL}"
  gpg_key_mail="$(bash "$SCRIPT_DIR/gpg-email-by-note.sh" "$GPG_SYNC_NOTE")"
  [[ -n "$gpg_key_mail" ]] || {
    echo "Could not determine a GPG key" >&2
    exit 1
  }
  echo "Using detected GPG key: $gpg_key_mail"
fi

expand_env() {
  local input=$1 output="" prefix rest name replacement

  while [[ "$input" == *'$'* ]]; do
    prefix=${input%%\$*}
    output+=$prefix
    rest=${input#*\$}

    if [[ "$rest" == \{* ]]; then
      rest=${rest#\{}
      if [[ "$rest" == *\}* ]]; then
        name=${rest%%\}*}
        rest=${rest#*\}}
      else
        output+='$'
        input=$rest
        continue
      fi
    elif [[ "$rest" =~ ^([a-zA-Z_][a-zA-Z0-9_]*) ]]; then
      name=${BASH_REMATCH[1]}
      rest=${rest#"$name"}
    else
      output+='$'
      input=$rest
      continue
    fi

    if [[ "$name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ && -v "$name" ]]; then
      replacement=${!name}
    else
      replacement=""
    fi

    output+=$replacement
    input=$rest
  done

  printf '%s%s' "$output" "$input"
}

if ! signer_fpr="$(
  gpg --batch --with-colons --list-keys "$gpg_key_mail" 2>/dev/null |
    awk -F: '$1 == "fpr" && !found { print $10; found = 1 }'
)"; then
  echo "Could not look up the public key for: $gpg_key_mail" >&2
  exit 1
fi

[[ -n "$signer_fpr" ]] || {
  echo "Could not find the public key for: $gpg_key_mail" >&2
  exit 1
}

[[ "$sync_name" =~ ^[A-Za-z0-9._-]+$ && "$sync_name" != "." && "$sync_name" != ".." ]] || {
  echo "Invalid SyncName: use only letters, numbers, ., _ or -" >&2
  exit 2
}

# Expand a leading ~ and variable references in the supplied paths.
local_path="${local_path/#\~/$HOME}"
remote_path="${remote_path/#\~/$HOME}"
local_path="$(expand_env "$local_path")"
remote_path="$(expand_env "$remote_path")"

case "$action" in
  --push)
    sudo test -d "$local_path" || {
      echo "Local directory not found or not accessible to root: $local_path" >&2
      exit 1
    }

    local_path="$(sudo realpath -e -- "$local_path")"
    local_parent="$(dirname -- "$local_path")"
    local_base="$(basename -- "$local_path")"

    [[ -d "$remote_path" && -w "$remote_path" && -x "$remote_path" ]] || {
      echo "Remote directory must exist and be writable/searchable by $USER: $remote_path" >&2
      exit 1
    }
    remote_path="$(cd -- "$remote_path" && pwd -P)"

    tmpdir="$(mktemp -d "$remote_path/.mysync.XXXXXX")"
    trap 'rm -rf -- "$tmpdir"' EXIT

    archive="$tmpdir/${sync_name}.gpg"
    sudo tar --xattrs -C "$local_parent" -cpf - -- "$local_base" |
      gpg --batch --encrypt --sign \
        --local-user "$signer_fpr" \
        --recipient "$gpg_key_mail" \
        --output "$archive"

    mv -f -- "$tmpdir/${sync_name}.gpg" "$remote_path/${sync_name}.gpg"
    rm -rf -- "$tmpdir"
    trap - EXIT
    ;;
  --pull)
    encrypted="${remote_path%/}/${sync_name}.gpg"
    [[ -f "$encrypted" ]] || {
      echo "Encrypted archive not found: $encrypted" >&2
      exit 1
    }

    mkdir -p -- "$(dirname -- "$local_path")"
    gpg --batch --decrypt --assert-signer "$signer_fpr" -- "$encrypted" |
      sudo tar --xattrs -xpf - -C "$(dirname -- "$local_path")"
    ;;
esac

