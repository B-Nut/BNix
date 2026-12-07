BNix is a NixOS live ISO playground created by BNut(@muccc)

- The main goal is a custom live OS playground
  - It can easily be restored to a personalized workstation installation to play and code with.

- Prepared to load user data and dotfiles from an encrypted partition into RAM at boot.
- Only data copied back to your stick is retained from runtime, there is some tooling for that.
- Enjoy a mobile OS where you control 100% of what is retained and replayed.
- Security is not the main purpose of this installation:
  - Trust the device you run this on!
  - Trust the software you are running!
  - Beware of data loss!

- The installation device can immediately be removed after being logged in.
  - Tinker with the OS with your data away from crashes and corruption.
  - As always: Your hardware is still vulnerable to faulty, erronious or malicious software.

It ships with all nix and shell scripts to enable itself:
- Modify, update, or upgrade the distribution
- Create or update BNix USB devices

It boots into RAM by default! (optional)
This is still a non memory optimised desktop installation.
Though you *can* just change the config.
- Fresh boot reading USB -> ~3GB
- Fresh boot copy to RAM -> ~8GB
- Building an ISO as is: +~12GB

The `anonymous` behaves largely like the NixOS live-iso and does not look for encrypted drives on boot.
I provide my own iso configuration as example.
It configures an encrypted drive and uses a password hashfile from there as well.

