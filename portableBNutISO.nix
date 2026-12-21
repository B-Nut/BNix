# Run `./update.sh` with the installation drive attached to apply the changes!
{ pkgs, modulesPath, lib, ... }: let
  computerName = "BNix";
  installationName = "bnut";

  # Get a new hashed password in a shell with "$ mkpasswd [yourpassword]"
  # Expecting the plain result text in a file named "passwordHash" in the "TravelData" root.
  username = "bnut";

  # Wont try to mount and load user data with empty strings
  # To name your encrpypted partition using `/dev/sda1` as example:
  # `sudo cryptsetup config /dev/sda1 --label="TravelLuks"
  travelDataEncryptedName = "TravelLuks";
  travelDataDecryptedName = "TravelData";
in {
  imports = [
    ./nixpkgs-repo/nixos/modules/installer/cd-dvd/installation-cd-base.nix
    ./bnix-tools/bnix-tools.nix
  ];
  config = lib.mkMerge [
    {

    # use the latest Linux kernel
    # boot.kernelPackages = pkgs.linuxPackages_latest;
    # boot.kernelParams = [ "copytoram" ];
    boot.zfs.forceImportRoot=false;

    # Using a chill compression. Remove for a slightly smaller iso size.
    #isoImage.squashfsCompression = "gzip -Xcompression-level 1";
    # Using a slightly tighter compression
    isoImage.squashfsCompression = "zstd -Xcompression-level 6 -b 1M";

    system.nixos.variant_id = lib.toLower "${computerName}-${installationName}";
    isoImage.edition = "${computerName}-${installationName}";
    isoImage.prependToMenuLabel = "${computerName}-${installationName} - ";
    environment.variables = rec {
      PERSISTENCE_ID  = "${installationName}";
      # Finds gpg key for de/encryption by it's "note"
      GPG_SYNC_NOTE = "bnix-sync";
      EDITOR = "hx"; # Something else defaults this to `nano`
    };

    # Brings you the current state of the BNix build scripts
    bnixTools = {
      enable = true;
      gpgSync = {
        userdata = {
          localPath = "$HOME/TravelData/persistence$PERSISTENCE_ID";
          remotePath = "$HOME/Nextcloud/userdata";
        };
        notes = {
          localPath = "$HOME/notes";
          remotePath = "$HOME/Nextcloud/Notes";
        };
      };
    };

    # allow nix-copy to live system
    nix.settings.trusted-users = [ "${username}" ];

    networking = {
      hostName = "${computerName}"; # Define your hostname.
      networkmanager.enable = true;  # Easiest to use and most distros use this by default.
    };

    hardware.bluetooth.enable = true;
    hardware.bluetooth.powerOnBoot = false;
    hardware.graphics = {
      enable = true;
      enable32Bit = true;
    };

    # Set your time zone.
    time.timeZone = "Europe/Amsterdam";
    i18n.defaultLocale = "en_GB.UTF-8";
    i18n.extraLocales = ["de_DE.UTF-8/UTF-8"];
    i18n.extraLocaleSettings = {
      LC_ALL = "de_DE.UTF-8";
    };

    console.keyMap = "bone";

    services = {
      xserver = {
        enable = true;
        # Configure keymap in X11
        xkb = {
         layout = "de";
         variant = "bone";
        };
      };

      # Enable the X11 windowing system.
      desktopManager.plasma6.enable = true;

      #displayManager = {
      #	autoLogin.enable = true;
      #	autoLogin.user = "${username}";
      #};

      # VPN? :3
      mullvad-vpn = {
        enable = true;
        gui.enable = true;
      };
    };

    users.users.${username} = {
      hashedPasswordFile = "/mnt/persistence/passwordHash";
      isNormalUser = true;
      extraGroups = [
        "wheel" # Enable ‘sudo’ for the user.
      ];
      packages = with pkgs; [
        keepassxc
        testdisk-qt
        markdown-oxide # Replaces Obsidian(?)
        nextcloud-client
        qpwgraph
        libreoffice

        # Gaming
        pcsx2

        # kde pakcages
        kdePackages.kcalc
        kdePackages.korganizer
      ];
    };
    users.mutableUsers = false;

    programs = {
      firefox.enable = true;
      git = {
        enable = true;
        config = {
          user.name = "${username}";
          user.email = "${username}@${computerName}";
          core.editor = "hx"; # Helix editor default

          pull.rebase = true;
        };
      };

      gnupg.agent = {
        enable = true;
        pinentryPackage = pkgs.pinentry-gnome3;
      #  enableSSHSupport = true;
      };
    };

    #nixpkgs.config.allowUnfree = true;

    # List packages installed in system profile. To search, run:
    # $ nix search wget
    environment.systemPackages = with pkgs; [
      btop
      helix
      git
      gitui
      gnome-disk-utility
      gparted
      inotify-tools
    ];

  }
  (lib.mkIf ("${travelDataDecryptedName}" != "" && "${travelDataEncryptedName}" != "") {

    # Mounts decrypted drive as early as possible to read the password hash
    fileSystems.persistence = {
      mountPoint = "/mnt/persistence";
      device = "/dev/mapper/${travelDataDecryptedName}";
      fsType = "ext4";
      options = [ "ro" ]; # Mounts read-only to load userdata
      neededForBoot = true;
      encrypted = {
        enable = true;
        blkDev = "/dev/disk/by-label/${travelDataEncryptedName}";
        label = "${travelDataDecryptedName}";
      };
    };

    # Runs copy scripts to load user data in fresh system
    systemd.services.loadTravelData = {
      description = "Runs travel data script to copy";
      script = "/mnt/persistence/load_persistence.sh ${installationName}";
      postStop = "systemd-umount /mnt/persistence"; # Unmounts RO mount after boot operations
      after  = [ "local-fs.target" "paths.target" ];
      wantedBy = [ "multi-user.target" ];
    };
    
    # Mounts on demand in user directory
    fileSystems.TravelData = {
      mountPoint = "/home/${username}/${travelDataDecryptedName}";
      device = "/dev/mapper/${travelDataDecryptedName}";
      fsType = "ext4";
      options = [ "rw,noauto" ]; # Mounts writeable on demand
      encrypted = {
        enable = true;
        blkDev = "/dev/disk/by-label/${travelDataEncryptedName}";
        label = "${travelDataDecryptedName}";
      };
    };

  }
  )
  ];
}

