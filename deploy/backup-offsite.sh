#!/usr/bin/env bash
# Dumps the database and copies the dump, encrypted, to storage off the server.
#
# The dumps a deploy takes sit on the same disk as the database, so losing the
# server loses both. This script is the copy that survives that.
#
# Runs ON THE SERVER, once a night, from the deploy user's crontab. Every deploy
# writes the current version of this file beside deploy.sh. In order:
#
#   1. refuse to run unless the destination is an encrypting rclone remote
#   2. dump the database, the same checked dump a deploy takes
#   3. upload it
#   4. confirm the upload is listed at the destination
#
# A failure at any step stops the script with a non-zero exit.
#
# THIS SCRIPT NEVER DELETES ANYTHING OFF THE SERVER. Old copies expire through
# rules on the storage itself, so the key this server holds can add copies but
# cannot remove them. Someone who takes over the server cannot wipe the
# backups with it.
#
# ENCRYPTION. The dump holds health-related data, so the storage provider must
# not be able to read it. rclone's "crypt" remote encrypts file contents and
# file names on this server before anything is sent. The script checks the
# remote's type and stops if it is anything else.
#
# ONE-TIME SETUP AT THE STORAGE PROVIDER (Backblaze B2), by a person:
#
#   1. a private bucket with Object Lock on, and a default retention of 30
#      days, so no copy can be deleted or overwritten for its first 30 days
#   2. a lifecycle rule on the bucket that removes copies after 31 days
#   3. an application key limited to that bucket with listBuckets, listFiles
#      and writeFiles only. No deleteFiles. This is the key the server uses
#   4. for the home copy, a second key with listFiles and readFiles only, used
#      by the Mac to pull copies down. The server never holds that key
#
# ONE-TIME SETUP ON THE SERVER, by a person:
#
#   sudo apt install rclone
#   rclone config        # first a remote for the storage provider,
#                        # then a remote of type "crypt" that wraps it
#   crontab -e           # then add this line (03:17 UTC every night):
#
#   17 3 * * * cd /opt/fitt && BACKUP_REMOTE=<crypt remote>:nightly bash backup-offsite.sh >> backups/nightly.log 2>&1
#
# KEEP THE CRYPT PASSWORD SOMEWHERE THAT IS NOT THIS SERVER. It lives in the
# rclone config on this machine. If the server is lost and the password with
# it, the copies cannot be read by anyone.
#
# TO RESTORE, on any machine with rclone and the same crypt remote configured:
#
#   rclone lsf <crypt remote>:nightly
#   rclone copy <crypt remote>:nightly/<file>.sql.gz .
#
# then load the file as the header of deploy.sh describes.
#
# deploy/test-backup-offsite.sh exercises this against the local stack.
#
# This prints file names and sizes, never file contents and never a value from
# the rclone config or .env.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Loads backup_database and the settings it reads. deploy.sh only starts a
# deploy when it is run directly, so loading it here deploys nothing.
# shellcheck source=deploy/deploy.sh
source "$HERE/deploy.sh"

# Where the copies go, as an rclone path: "<crypt remote>:<folder>".
BACKUP_REMOTE="${BACKUP_REMOTE:-}"
# Nightly dumps kept on the server's own disk.
KEEP_NIGHTLY_LOCAL="${KEEP_NIGHTLY_LOCAL:-7}"
RCLONE="${RCLONE:-rclone}"

# Stops unless the destination is a remote that encrypts before it sends.
require_encrypted_remote() {
    local name="${BACKUP_REMOTE%%:*}"
    if [[ -z "$BACKUP_REMOTE" || "$name" == "$BACKUP_REMOTE" || -z "$name" ]]; then
        echo "BACKUP_REMOTE must be an rclone path such as offsite:nightly." >&2
        return 2
    fi
    if ! command -v "$RCLONE" >/dev/null 2>&1; then
        echo "rclone is not installed, so nothing can be copied off the server." >&2
        return 1
    fi
    # "listremotes --long" prints one "name: type" line per remote and nothing
    # else from the config, so no stored secret passes through here.
    local kind
    kind="$("$RCLONE" listremotes --long | awk -v remote="$name:" '$1 == remote { print $2 }')"
    if [[ -z "$kind" ]]; then
        echo "rclone has no remote named $name." >&2
        return 1
    fi
    if [[ "$kind" != "crypt" ]]; then
        echo "The remote $name is of type $kind, not crypt. Refusing to upload an unencrypted dump." >&2
        return 1
    fi
}

# Uploads one file and confirms the destination lists it.
upload_dump() {
    local file="$1"
    local name
    name="$(basename "$file")"
    # rclone compares size and checksum after a transfer and fails if they differ.
    if ! "$RCLONE" copyto "$file" "$BACKUP_REMOTE/$name"; then
        echo "The upload of $name failed." >&2
        return 1
    fi
    if ! "$RCLONE" lsf --files-only "$BACKUP_REMOTE" | grep -Fxq "$name"; then
        echo "The upload of $name reported success, but the destination does not list it." >&2
        return 1
    fi
}

offsite_main() {
    cd "$DEPLOY_DIR"
    require_encrypted_remote

    local report file
    report="$(backup_database db nightly "$KEEP_NIGHTLY_LOCAL")"
    printf '%s\n' "$report"
    file="$(printf '%s\n' "$report" | sed -n 's/^Database dumped: \(.*\) (.*/\1/p')"
    if [[ -z "$file" ]]; then
        # backup_database treats a missing container as nothing to do, which is
        # right before a first deploy. For a nightly backup it is a failure.
        echo "No dump was written, so there is nothing to copy off the server." >&2
        return 1
    fi

    upload_dump "$file"
    echo "Off-server copy done: $(basename "$file") at $(date -u +%Y-%m-%dT%H:%M:%SZ)"
}

# Lets a test load the functions without starting a backup.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    offsite_main "$@"
fi
