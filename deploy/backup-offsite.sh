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
#   5. write the time of this good run to a stamp file
#
# A failure at any step stops the script with a non-zero exit, and runs the
# notice hook described below.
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
#   17 3 * * * cd /opt/fitt && mkdir -p backups && BACKUP_REMOTE=<crypt remote>:nightly bash backup-offsite.sh >> backups/nightly.log 2>&1
#
# "mkdir -p backups" is there because the shell opens the log before the script
# starts. Without the folder, the first run would fail with nothing written.
#
# THE STAMP FILE. After a run whose upload was confirmed, the script writes the
# time, in UTC, as one line such as 2026-12-16T03:17:42Z, to
#
#   backups/offsite-last-success
#
# The file is replaced in one step, so a reader never sees half a line. A
# failed run leaves it alone. A stamp older than about a day means the nightly
# copy has stopped, whatever the reason, including cron not running at all.
#
# THE NOTICE HOOK. Set BACKUP_NOTIFY_CMD to a command line and the script runs
# it once when a run fails, with a short message added as its last argument.
# The message gives the time and the exit code and points at the log. It holds
# no remote name, no file name and no value from any config. To set it, put a
# line above the cron line in the crontab:
#
#   BACKUP_NOTIFY_CMD=/opt/fitt/notify.sh
#
# The hook's own output is thrown away, because the command may hold an address
# that should stay out of the log. Only its exit code is logged. A hook that
# fails does not change this script's exit code. The script does not time the
# hook, so give the command its own time limit (curl --max-time, for one): a
# hook that hangs holds the cron job open. With BACKUP_NOTIFY_CMD unset, a
# failure is written to the log and nobody is told.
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

# A command line to run once when a run fails. Empty means no notice is sent.
BACKUP_NOTIFY_CMD="${BACKUP_NOTIFY_CMD:-}"

# Runs as the script exits. After a failure it runs the notice hook once, then
# exits with the code the failure gave, whatever the hook did.
notify_on_failure() {
    local rc=$?
    trap - EXIT
    set +e
    if [[ "$rc" -eq 0 ]]; then
        exit 0
    fi
    local now message hook_rc
    now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "Off-server copy FAILED at $now with exit code $rc." >&2
    if [[ -z "$BACKUP_NOTIFY_CMD" ]]; then
        echo "BACKUP_NOTIFY_CMD is not set, so no notice was sent." >&2
        exit "$rc"
    fi
    message="FITT nightly off-server backup failed at $now with exit code $rc. See backups/nightly.log on the server."
    # The message is passed as an argument, not pasted into the command line, so
    # nothing in it is read as shell code. The command itself is never printed.
    bash -c "$BACKUP_NOTIFY_CMD \"\$1\"" backup-notify "$message" </dev/null >/dev/null 2>&1
    hook_rc=$?
    if [[ "$hook_rc" -eq 0 ]]; then
        echo "The notice hook ran." >&2
    else
        echo "The notice hook failed with exit code $hook_rc, so the notice may not have been sent." >&2
    fi
    exit "$rc"
}

# Set before anything else can fail, and only for a real run: a test that
# loads the functions must not get this script's exit handling.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    trap notify_on_failure EXIT
fi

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

# Records the time of a run whose upload was confirmed. The line is written to
# a second file first and then moved over the stamp, so the stamp is replaced
# in one step and is never half written.
write_success_stamp() {
    local stamp="$BACKUP_DIR/offsite-last-success"
    printf '%s\n' "$1" > "$stamp.partial"
    mv -f "$stamp.partial" "$stamp"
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
    local now
    now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    write_success_stamp "$now"
    echo "Off-server copy done: $(basename "$file") at $now"
}

# Lets a test load the functions without starting a backup.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    offsite_main "$@"
fi
