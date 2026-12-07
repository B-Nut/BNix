cp -axt / `dirname "$0"`/persistence$1/*
systemctl restart NetworkManager.service mullvad-daemon.service
