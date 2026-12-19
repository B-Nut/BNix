{ config, lib, pkgs, ... }:

let
  bnixToolFiles = builtins.path {
    name = "bnix-tools";
    path = ../.;
    filter = path: type:
      let
        base = builtins.baseNameOf path;
      in
        base != "result"
        && !(type == "directory" && base == ".git");
  };

  copyBnixTools = pkgs.writeShellScript "copy-bnix-tools" ''
    if [[ -z "''${HOME:-}" ]]; then
      echo "HOME is not set; cannot copy BNix files." >&2
      exit 1
    fi

    target="$HOME/BNix"
    ${pkgs.coreutils}/bin/mkdir -p "$target"
    ${pkgs.coreutils}/bin/cp -RLn /etc/bnix/. "$target/"
    ${pkgs.coreutils}/bin/chmod -R u+w "$target"
  '';

  mkBnixCommand = name: script: pkgs.writeShellApplication {
    inherit name;
    text = ''
      if [[ -z "''${HOME:-}" ]]; then
        echo "HOME is not set." >&2
        exit 1
      fi

      script="$HOME/BNix/bnix-tools/${script}"
      if [[ ! -f "$script" ]]; then
        echo "BNix script not found: $script" >&2
        exit 1
      fi

      exec ${pkgs.bash}/bin/bash "$script" "$@"
    '';
  };

  bnixCommands = [
    (mkBnixCommand "bnix-upgrade" "upgrade.sh")
    (mkBnixCommand "bnix-update" "update.sh")
    (mkBnixCommand "bnix-update-verbatim" "update_verbatim.sh")
    (mkBnixCommand "bnix-build-iso" "buildIso.sh")
    (mkBnixCommand "bnix-write-iso" "iso2Device.sh")
    (mkBnixCommand "bnix-write-result" "result2Device.sh")
    (mkBnixCommand "bnix-create-new-usb" "create_usb.sh")
  ];

in
{
  options.bnixTools.enable =
    lib.mkEnableOption "Copies files to build BNix ISOs";

  config = lib.mkIf config.bnixTools.enable {
    # NixOS-managed, store-backed files under /etc/bnix.
    environment.etc."bnix".source = bnixToolFiles;

    # Add the generated command wrappers to the system PATH.
    environment.systemPackages = bnixCommands;

    systemd.user.services.copy-bnix-tools = {
      enable = true;
      description = "Copies files to build BNix ISOs";
      wantedBy = [ "default.target" ];

      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${copyBnixTools}";
      };
    };
  };
}

