#!/usr/bin/env bash
# ==============================================================================
# Script Name : pikee-sync-uos.sh
# Description : Syncs UniFi OS Server (.unifi) local backups from the rootless
#               Podman container volume to a local Samba share and remote SSH
#               hosts. Files are first staged flat into a temporary directory
#               (stripping timestamp subdirectories) before syncing.
# Author      : woods
# Date        : 2027-01-01
#
# Destinations:
#   1. Local Samba Share : /media/shared/_unifi_backups/
#   2. Remote SSH Host 1 : woods@pishare.local:/media/SDshare/_unifi_backups/
#   3. Remote SSH Host 2 : woods@knix.local:/media/woods/Data/_unifi_backups/
#
# Requirements:
#   - Must run with root privileges (e.g., via sudo crontab) to read
#     /home/uosserver/.local/... container storage volumes.
#   - Passwordless SSH key access configured at /home/woods/.ssh/id_ed25519
#     with known hosts at /home/woods/.ssh/known_hosts.
#
# Behavior & Safety:
#   - Uses flock (/tmp/pikee-sync-uos.lock) to prevent overlapping cron runs.
#   - Aborts with exit code 1 if backup_src is missing or contains no .unifi
#     files (protects destinations from accidental --delete wipe).
#   - Automatically removes the temporary staging folder on function exit.
#   - Checks TCP port 22 availability (3s timeout) before attempting SSH syncs.
#   - Normalizes ownership (woods:woods) and permissions (D755, F644).
#   - Logs a timestamped divider header at the start of each run.
#
# Usage / Cron Example:
#   sudo ./pikee-sync-uos.sh
#   19,39,59 * * * * /bin/bash /home/woods/bin/pikee-sync-uos.sh >> /home/woods/pikee-sync.log 2>&1
# ==============================================================================

set -euo pipefail

# Prevent overlapping runs via flock
exec 200>/tmp/pikee-sync-uos.lock
flock -n 200 || exit 0

backup_src="/home/uosserver/.local/share/containers/storage/volumes/uosserver_data/_data/unifi-core/local-backups/"

ssh_cmd="ssh -i /home/woods/.ssh/id_ed25519 \
    -o UserKnownHostsFile=/home/woods/.ssh/known_hosts \
    -o BatchMode=yes \
    -o ConnectTimeout=5"

push_update()
{
    printf "\n\n========================================\n%s\n========================================\n" "$(date)"

    # Guardrail: Abort if source directory is missing or has no .unifi files
    if [ ! -d "$backup_src" ] || [ -z "$(find "$backup_src" -maxdepth 2 -name '*.unifi' 2>/dev/null)" ]; then
        echo "Backup source $backup_src is missing or has no .unifi files. Aborting sync." >&2
        exit 1
    fi

    # Stage .unifi files flat into a temporary directory (without timestamp subfolders)
    local stage_dir
    stage_dir=$(mktemp -d /tmp/uos-backup-stage.XXXXXX) || exit 1
    trap 'rm -rf "$stage_dir"' RETURN
    find "$backup_src" -maxdepth 2 -name '*.unifi' -exec cp -p {} "$stage_dir/" \;

    # 1. Sync to local Samba share
    rsync -avh --stats --itemize-changes --chown=woods:woods --chmod=D755,F644 \
        --include='*.unifi' --exclude='*' --delete \
        "$stage_dir/" "/media/shared/_unifi_backups/"

    # 2. Conditional sync to pishare.local via SSH
    if timeout 3 bash -c 'cat < /dev/null > /dev/tcp/pishare.local/22' 2>/dev/null; then
        rsync -avh --stats --itemize-changes --chown=woods:woods --chmod=D755,F644 \
            --include='*.unifi' --exclude='*' --delete \
            -e "$ssh_cmd" "$stage_dir/" "woods@pishare.local:/media/SDshare/_unifi_backups/"
    fi

    # 3. Conditional sync to knix.local via SSH
    if timeout 3 bash -c 'cat < /dev/null > /dev/tcp/knix.local/22' 2>/dev/null; then
        rsync -avh --stats --itemize-changes --chown=woods:woods --chmod=D755,F644 \
            --include='*.unifi' --exclude='*' --delete \
            -e "$ssh_cmd" "$stage_dir/" "woods@knix.local:/media/woods/Data/_unifi_backups/"
    fi
}

push_update
