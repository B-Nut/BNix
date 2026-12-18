# This is more a toolset than a working script.
systemctl restart systemd-udevd.service
systemctl --user daemon-reexec
systemctl daemon-reexec
# loginctl terminate-session $XDG_SESSION_ID
