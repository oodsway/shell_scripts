#!/usr/bin/env bash
# ==============================================================================
# Script Name : backup-host-configs.sh
# Description : Bundles critical system, network, LUKS, Samba, SSH, and cron
#               configurations into a dated, root/user-safe .tar.gz archive.
# Author      : woods
# Date        : 2027-01-01
#
# Usage:
#   ./backup-host-configs.sh [output_directory]
#   Example: ./backup-host-configs.sh /media/woods/Data/rpi_images/host-config-backups
# ==============================================================================

set -euo pipefail

out_dir="${1:-$HOME}"
host_name=$(hostname -s)
datestamp=$(date +%F)
archive_path="${out_dir%/}/${host_name}_configs_${datestamp}.tar.gz"

if [ ! -d "$out_dir" ]; then
    echo "Error: Output directory '$out_dir' does not exist." >&2
    exit 1
fi

stage_dir=$(mktemp -d /tmp/host-config-stage.XXXXXX) || exit 1
cleanup() {
    sudo rm -rf "$stage_dir"
}
trap cleanup EXIT

# Export user and root crontabs
crontab -l > "$stage_dir/crontab_${USER}.bak" 2>/dev/null || true
sudo crontab -l > "$stage_dir/crontab_root.bak" 2>/dev/null || true

# Candidate system and user config paths (auto-included if present)
candidates=(
    "/etc/fstab"
    "/etc/crypttab"
    "/etc/hosts"
    "/etc/hostname"
    "/etc/default/grub"
    "/etc/dracut.conf.d"
    "/etc/samba/smb.conf"
    "/var/lib/samba/private/passdb.tdb"
    "/etc/sudoers.d"
    "/etc/netplan"
    "/etc/network/interfaces"
    "/etc/NetworkManager/system-connections"
    "/etc/logrotate.d/pikee-sync"
    "/etc/apt/sources.list.d"
    "/boot/config.txt"
    "/boot/cmdline.txt"
    "/boot/firmware/config.txt"
    "/boot/firmware/cmdline.txt"
    "$HOME/.ssh"
    "/root/.ssh"
)

existing_items=()
for item in "${candidates[@]}"; do
    if sudo test -e "$item"; then
        existing_items+=("$item")
    fi
done

[ -s "$stage_dir/crontab_${USER}.bak" ] && existing_items+=("$stage_dir/crontab_${USER}.bak")
[ -s "$stage_dir/crontab_root.bak" ] && existing_items+=("$stage_dir/crontab_root.bak")

# Auto-detect LUKS encrypted devices and back up their headers if present
if command -v blkid >/dev/null 2>&1 && command -v cryptsetup >/dev/null 2>&1; then
    mapfile -t luks_devs < <(sudo blkid -t TYPE=crypto_LUKS -o device 2>/dev/null || true)
    if [ "${#luks_devs[@]}" -gt 0 ]; then
        mkdir -p "$stage_dir/luks-headers"
        for dev in "${luks_devs[@]}"; do
            dev_base=$(basename "$dev")
            dev_uuid=$(sudo blkid -s UUID -o value "$dev" 2>/dev/null || echo "unknown")
            header_file="$stage_dir/luks-headers/${dev_base}_${dev_uuid}.luksHeader"
            echo "Backing up LUKS header for $dev (UUID: $dev_uuid)..."
            sudo cryptsetup luksHeaderBackup "$dev" --header-backup-file "$header_file"
        done
        existing_items+=("$stage_dir/luks-headers")
    fi
fi

# Build compressed archive and restore user ownership
sudo tar -czf "$archive_path" "${existing_items[@]}" 2>/dev/null
sudo chown "$(id -u):$(id -g)" "$archive_path"
chmod 600 "$archive_path"

echo "Created: $archive_path"
tar -tzvf "$archive_path"
