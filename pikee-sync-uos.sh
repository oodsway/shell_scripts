#!/usr/bin/env bash

# Author: Woods Wannamaker
# Date: 2024-11-28
# System: Pi5 running UniFi OS Server 6.0.24 (Rootless Podman)
# Purpose: rsync UniFi Network Application backups (*.unf) from Podman volume to targets
# Source: https://lawrencesystems.com
#------------------------------------------------------------------------------
# Change Log: 2026-10-11 post upgrade to ubuntu server 26.04.1 LTS
# Use of .local hostnames required. Manual confirmation in ssh required 1x
# Replaced nc test with timeout test for network sync with knix & pishare.
# Replaced -avrhiO with -rlptDvrhiO which is handled via samba mount on pikee
# Change Log: 2026-12-12 production refinements
# Added flock overlap protection, lowercase variables, multi-line ssh_cmd
# Change Log: 2026-12-21 fork for UniFi OS Server 6.0.24 Network Application
# Updated backup_src to Podman uosserver_data Network autobackup volume
# Added empty/missing source guardrail before --delete
# Added --chown=woods:woods / --no-owner --no-group and --chmod=D755,F644
#------------------------------------------------------------------------------

# Prevent overlapping cron runs
exec 200>/tmp/pikee-sync.lock
flock -n 200 || exit 0

# Network Application (.unf) autobackup path inside rootless Podman volume.
# Verify exact path after enabling scheduled backups:
# sudo find /home/uosserver/.local/share/containers/storage/volumes/ -name "*.unf"
backup_src="/home/uosserver/.local/share/containers/storage/volumes/uosserver_data/_data/unifi/data/backup/autobackup/"

ssh_cmd="ssh \
    -i /home/woods/.ssh/id_ed25519 \
    -o UserKnownHostsFile=/home/woods/.ssh/known_hosts"

push_update()
{
    # Guardrail: Abort if source directory is missing or empty so --delete does not wipe targets
    if [ ! -d "$backup_src" ] || [ -z "$(ls -A "$backup_src" 2>/dev/null)" ]; then
        echo "Backup source $backup_src is missing or empty. Aborting sync." >&2
        exit 1
    fi

    # 1. Sync pikee to /media/shared/_unifi_backups (local samba share)
    rsync -rltDrhiO --chown=woods:woods --chmod=D755,F644 --delete \
        "$backup_src" /media/shared/_unifi_backups/

    # 2. Conditional sync to pishare.local/_unifi_backups via ssh
    if timeout 3 bash -c 'cat < /dev/null > /dev/tcp/pishare.local/22' 2>/dev/null; then
        rsync -rltrhiO --no-owner --no-group --chmod=D755,F644 --delete \
            -e "$ssh_cmd" \
            "$backup_src" woods@pishare.local:/media/SDshare/_unifi_backups/
    fi

    # 3. Conditional sync to knix.local at /media/woods/Data/_unifi_backups via ssh
    if timeout 3 bash -c 'cat < /dev/null > /dev/tcp/knix.local/22' 2>/dev/null; then
        rsync -rltrhiO --no-owner --no-group --chmod=D755,F644 --delete \
            -e "$ssh_cmd" \
            "$backup_src" woods@knix.local:/media/woods/Data/_unifi_backups/
    fi
}

push_update
