cd `dirname "$0"` # results link is put in the working dir...

iso_nix="${1:-$(
  if [[ "$PERSISTENCE_ID" == "bnut" ]]; then
    printf 'portableBNutISO.nix'
  else
    printf 'portableAnonymISO.nix'
  fi
)}"

echo "Building configuration from $iso_nix"

sudo nix-channel --update # Updates channel
nix-build '<nixpkgs/nixos>' -A config.system.build.isoImage -I nixos-config="$iso_nix"
