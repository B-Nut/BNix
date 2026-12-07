# v - verbose
# r - recursive
# R - keeps path structure of source fs (relative)
# x - don't cross filesystem boundaries (prevents recursive copying)
# l - copies symlinks as symlinks
# p - preserve permissions
# E - preserve executability
# A - preserve ACLs
# X - preserve extended attributes
# o - preserve owner
# g - preserve group
# t - preserve modification times
# U - preserve access (use) times
## N - preserve create (newness) times
## m - prunes empty dirs
# h - human readabl numbers
## i - creates a change-summary for all items
# P - keeps partially transferred files - shows progress
## n - dry run
#
# mkpath - creates destination dirs
# delete - deletes extraneous files from dest dirs

# Preserve user data
rsync -vrRxlpEAXogtUhP --mkpath --delete --exclude-from="`dirname "$0"`/rsync_ignore.txt" ~ `dirname "$0"`/persistence$1/
sudo rsync -vrRxlpEAXogtUhP --mkpath --delete --exclude-from="`dirname "$0"`/rsync_ignore.txt" /etc/NetworkManager /etc/mullvad-vpn `dirname "$0"`/persistence$1/
