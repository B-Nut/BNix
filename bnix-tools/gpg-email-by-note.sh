#!/usr/bin/env bash
# Vibed with GPT-6 Luna.
# Parses the `gpg --list-keys output to find the first exact matching note.
# The note is identified to be in brackets directly before the email.
set -o pipefail

if [[ $# -ne 1 ]]; then
  printf 'Usage: %s NOTE\n' "$0" >&2
  exit 2
fi

gpg --list-keys --with-colons |
  awk -F: -v note="$1" '
    $1 == "uid" {
      uid = $10
      if (match(uid, /<[^>]+>$/)) {
        email = substr(uid, RSTART + 1, RLENGTH - 2)
        sub(/[[:space:]]*<[^>]+>$/, "", uid)
        if (match(uid, /\([^()]*\)$/) &&
            substr(uid, RSTART + 1, RLENGTH - 2) == note) {
          print email
          found = 1
          exit
        }
      }
    }
    END { if (!found) exit 1 }
  '
