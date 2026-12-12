#!/usr/bin/env bash
# Rolls a published image tag onto the production server.
#
# Runs ON THE SERVER, started by the Deploy workflow, which writes this file and
# the new compose file into the deploy directory first. In order:
#
#   1. check the new compose file, then put it in place
#   2. pull the images
#   3. dump the database, because the new backend may migrate it on start
#   4. start the new containers
#   5. wait until the backend reports healthy, and fail the deploy if it does not
#   6. fetch the API health route and the web root through the new Caddy
#      container, and fail the deploy if either does not answer
#
# Steps 1 to 3 change nothing that is running, so a failure there leaves the
# site as it was. Nothing here rolls back by itself: a migration may already
# have run by the time step 5 fails, and choosing between the old image and the
# dump is a decision for a person.
#
# To restore a dump by hand, on the server, with the backend stopped:
#
#   gzip -dc backups/<file>.sql.gz | docker compose -f docker-compose.prod.yml \
#       exec -T mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -u root "$MYSQL_DATABASE"'
#
# deploy/test-deploy.sh exercises the functions below against the local stack.
#
# The output of this script lands in a public Actions log. It prints file names
# and container states, never application logs, never a response body and never
# a value from .env. curl must be installed on the server.
set -euo pipefail

DEPLOY_DIR="${DEPLOY_DIR:-/opt/fitt}"
COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.prod.yml}"
BACKUP_DIR="${BACKUP_DIR:-$DEPLOY_DIR/backups}"
# Dumps taken before a deploy. Older ones are removed.
KEEP_BACKUPS="${KEEP_BACKUPS:-10}"
# The backend's own health check allows 60 seconds to start and then needs up to
# three failed checks 30 seconds apart to call itself unhealthy.
HEALTH_TIMEOUT_SECONDS="${HEALTH_TIMEOUT_SECONDS:-240}"
# How long the new Caddy container gets to serve the site once the backend is
# healthy. A first certificate for a new domain can take part of this.
SITE_TIMEOUT_SECONDS="${SITE_TIMEOUT_SECONDS:-60}"
# Extra curl options for the site check. Only the local test sets it, to accept
# the certificate from Caddy's internal CA. Production never sets it.
SITE_CURL_OPTS="${SITE_CURL_OPTS:-}"

compose() {
    docker compose -f "$COMPOSE_FILE" "$@"
}

# The tag the server is running now, read before anything is changed.
current_tag() {
    sed -n 's/^IMAGE_TAG=//p' .env | head -n 1
}

# The domain Caddy serves. Unlike IMAGE_TAG, this line is written by hand, so
# it is read the way Compose reads it: without surrounding quotes, blanks, a
# Windows line ending or a comment after the value. Otherwise curl would ask
# for a name Caddy does not serve and every deploy would fail.
site_domain() {
    local raw value
    # The last line wins, as in Compose, and "export DOMAIN=" or blanks before
    # the name are read like a plain line.
    raw="$(sed -n 's/^[[:space:]]*\(export[[:space:]][[:space:]]*\)\{0,1\}DOMAIN=//p' .env | tail -n 1)"
    # Leading blanks go first, so a quoted value is seen as one.
    value="${raw#"${raw%%[![:space:]]*}"}"
    case "$value" in
        # A quoted value ends at its closing quote. A # inside the quotes is
        # part of it, and a comment or a Windows line ending after them is not.
        \"*\"*) value="${value#\"}"; value="${value%%\"*}" ;;
        \'*\'*) value="${value#\'}"; value="${value%%\'*}" ;;
        *)
            # An unquoted value ends where a comment starts, which is a # with
            # a blank before it. Blanks around it go too, and they include the
            # \r that a file saved on Windows leaves at the end of the line.
            value="${raw%%[[:space:]]#*}"
            value="${value#"${value%%[![:space:]]*}"}"
            value="${value%"${value##*[![:space:]]}"}"
            value="${value%\"}"; value="${value#\"}"
            value="${value%\'}"; value="${value#\'}"
            ;;
    esac
    printf '%s\n' "$value"
}

require_curl() {
    if ! command -v curl >/dev/null 2>&1; then
        echo "curl is not installed, so the site cannot be checked. Install curl and deploy again." >&2
        return 1
    fi
}

# The workflow leaves the compose file from the commit being deployed beside the
# live one. It is checked with the new tag before it replaces anything, and the
# old one is kept so the previous deploy can be put back by hand.
install_compose_file() {
    local incoming="$COMPOSE_FILE.new"
    if [[ ! -f "$incoming" ]]; then
        echo "No new compose file was sent, keeping the one on the server."
        return 0
    fi
    # Checked by hand, not left to "set -e": a function called inside a condition
    # runs with that switched off, and this check must never be skipped.
    if ! docker compose -f "$incoming" config --quiet; then
        echo "The new compose file is not valid. The one on the server was kept." >&2
        return 1
    fi
    if [[ -f "$COMPOSE_FILE" ]]; then
        cp -p "$COMPOSE_FILE" "$COMPOSE_FILE.previous"
    fi
    mv "$incoming" "$COMPOSE_FILE"
    echo "Compose file updated."
}

# Writes a compressed dump of the database and prints its path on the last line.
# A dump is only kept once it has been read back to its final line, so a file in
# the backup directory is always a complete one.
#
# The second argument names the kind of dump and the third says how many of that
# kind to keep. A deploy uses the defaults; backup-offsite.sh asks for "nightly"
# with its own count, so the two kinds never prune each other.
backup_database() {
    local label="${1:-unknown}"
    local prefix="${2:-pre-deploy}"
    local keep="${3:-$KEEP_BACKUPS}"
    local container
    container="$(compose ps --all --quiet mysql 2>/dev/null || true)"
    if [[ -z "$container" ]]; then
        echo "No database container exists yet, so there is nothing to dump."
        return 0
    fi
    if [[ "$(docker inspect --format '{{.State.Running}}' "$container")" != "true" ]]; then
        echo "The database container exists but is not running, so it cannot be dumped." >&2
        echo "Start it, or dump it by hand, before deploying over it." >&2
        return 1
    fi

    mkdir -p "$BACKUP_DIR"
    chmod 700 "$BACKUP_DIR"
    local file="$BACKUP_DIR/$prefix-$(date -u +%Y%m%dT%H%M%SZ)-${label:0:12}.sql.gz"

    # The password is read inside the container from its own environment, and
    # passed to mysqldump through MYSQL_PWD so it never appears in a process list.
    # --single-transaction gives a consistent snapshot without locking the tables.
    # pipefail (set at the top) makes a failed mysqldump fail the whole line,
    # even though gzip after it succeeds.
    if ! compose exec -T mysql sh -c \
        'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysqldump --single-transaction --routines --triggers --no-tablespaces -u root "$MYSQL_DATABASE"' \
        | gzip > "$file.partial"; then
        echo "mysqldump failed, so no dump was kept." >&2
        rm -f "$file.partial"
        return 1
    fi

    # mysqldump writes "Dump completed" as its last line only when it got to the end.
    if ! gzip -t "$file.partial" || ! gzip -dc "$file.partial" | tail -n 1 | grep -q 'Dump completed'; then
        echo "The dump did not finish, so no dump was kept." >&2
        rm -f "$file.partial"
        return 1
    fi
    mv "$file.partial" "$file"
    chmod 600 "$file"

    # Newest first; everything past the ones to keep goes.
    local old
    ls -1t "$BACKUP_DIR"/"$prefix"-*.sql.gz | tail -n +"$((keep + 1))" | while IFS= read -r old; do
        rm -f "$old"
    done

    echo "Database dumped: $file ($(du -h "$file" | cut -f1))"
}

# Waits for the backend's health check to pass. A container that has stopped, or
# one whose check has failed, ends the wait at once; one that keeps restarting
# never reports healthy and runs into the timeout.
wait_for_backend() {
    local waited=0 container state health
    while (( waited < HEALTH_TIMEOUT_SECONDS )); do
        container="$(compose ps --all --quiet backend 2>/dev/null || true)"
        if [[ -n "$container" ]]; then
            state="$(docker inspect --format '{{.State.Status}}' "$container")"
            health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$container")"
            if [[ "$health" == "healthy" ]]; then
                echo "Backend is healthy after ${waited}s."
                return 0
            fi
            if [[ "$health" == "unhealthy" || "$state" == "exited" || "$state" == "dead" ]]; then
                echo "Backend is $state, health $health, after ${waited}s." >&2
                return 1
            fi
        fi
        sleep 5
        waited=$((waited + 5))
    done
    echo "Backend did not report healthy within ${HEALTH_TIMEOUT_SECONDS}s." >&2
    return 1
}

# Fetches the site the way a visitor reaches it: over HTTPS through the new Caddy
# container. The API health route proves the proxy to the backend, and the root
# proves the static web image. The name is pointed at this machine, so the check
# does not depend on DNS. Only pass or fail is printed, never a response body,
# and curl's own errors are dropped because they can carry the domain.
wait_for_site() {
    require_curl || return 1
    local domain
    domain="$(site_domain)"
    if [[ -z "$domain" ]]; then
        echo "DOMAIN is not set in .env, so the site cannot be checked." >&2
        return 1
    fi
    local -a extra=()
    if [[ -n "$SITE_CURL_OPTS" ]]; then
        # A value left in a login shell would quietly turn off the certificate
        # check, so say so in the job log. The value itself stays out of the
        # log, because it could one day hold a header or a password.
        echo "Note: SITE_CURL_OPTS is set for the site check." >&2
    fi
    read -r -a extra <<< "$SITE_CURL_OPTS"
    local start=$SECONDS failed path left
    while :; do
        failed=""
        for path in /api/health /; do
            # The odd expansion keeps an empty array working under "set -u" in bash 3.
            if ! curl -fsS -o /dev/null --max-time 10 ${extra[@]+"${extra[@]}"} \
                --resolve "$domain:443:127.0.0.1" "https://$domain$path" 2>/dev/null; then
                failed="$path"
                break
            fi
        done
        if [[ -z "$failed" ]]; then
            echo "Site check passed for /api/health and / after $((SECONDS - start))s."
            return 0
        fi
        left=$((start + SITE_TIMEOUT_SECONDS - SECONDS))
        if (( left <= 0 )); then
            break
        fi
        sleep $(( left < 5 ? left : 5 ))
    done
    echo "Site check failed for $failed within ${SITE_TIMEOUT_SECONDS}s." >&2
    return 1
}

# What a person needs to pick up a failed deploy, without putting the
# application's own log lines into a public job log. The third argument says
# which check failed: "backend" (the default) or "site".
report_failure() {
    local previous="$1" dump="$2" reason="${3:-backend}"
    local log="$DEPLOY_DIR/deploy-failure-$(date -u +%Y%m%dT%H%M%SZ).log"
    local headline="the new backend is not healthy" saved="Backend log"
    # The file is made private before any log line goes into it.
    : > "$log"
    chmod 600 "$log"
    compose logs --no-color --tail 300 backend >> "$log" 2>&1 || true
    if [[ "$reason" == site ]]; then
        headline="the site check through Caddy did not pass"
        saved="Backend and Caddy logs"
        compose logs --no-color --tail 100 caddy >> "$log" 2>&1 || true
    fi
    {
        echo "DEPLOY FAILED: $headline. Nothing was rolled back."
        echo "Container states:"
        compose ps --all || true
        echo "$saved saved on the server: $log"
        echo "Tag that was running before: ${previous:-none}"
        echo "Dump taken before this deploy: ${dump:-none}"
        echo "To go back, run this workflow again with the earlier tag. If a migration"
        echo "already ran and the earlier build cannot start on the new schema, restore the dump."
    } >&2
}

main() {
    : "${IMAGE_TAG:?IMAGE_TAG is required}"
    : "${GHCR_TOKEN:?GHCR_TOKEN is required}"
    : "${GHCR_ACTOR:?GHCR_ACTOR is required}"
    if ! [[ "$IMAGE_TAG" =~ ^[0-9a-f]{40}$ ]]; then
        echo "IMAGE_TAG must be a full 40-character lowercase commit SHA" >&2
        exit 1
    fi
    # Refused here, before anything changes, and not after the new containers
    # are already up.
    require_curl || exit 1

    cd "$DEPLOY_DIR"
    if [[ -z "$(site_domain)" ]]; then
        echo "DOMAIN is not set in .env, so the site cannot be checked. Nothing was changed." >&2
        exit 1
    fi
    local previous
    previous="$(current_tag)"
    echo "Deploying $IMAGE_TAG over ${previous:-nothing}."

    # Compose takes IMAGE_TAG from the environment ahead of .env, so everything
    # below runs against the new tag before .env is rewritten.
    export IMAGE_TAG

    # The registry login lasts only as long as this script, however it ends.
    trap 'docker logout ghcr.io >/dev/null 2>&1 || true' EXIT
    echo "$GHCR_TOKEN" | docker login ghcr.io -u "$GHCR_ACTOR" --password-stdin >/dev/null

    install_compose_file
    compose pull --quiet

    local dump_report dump=""
    dump_report="$(backup_database "$previous")"
    echo "$dump_report"
    case "$dump_report" in
        *"Database dumped: "*) dump="${dump_report##*Database dumped: }" ;;
    esac

    # From here on the running site changes.
    sed -i "s/^IMAGE_TAG=.*/IMAGE_TAG=${IMAGE_TAG}/" .env
    compose up -d --remove-orphans

    if ! wait_for_backend; then
        report_failure "$previous" "$dump"
        exit 1
    fi
    if ! wait_for_site; then
        report_failure "$previous" "$dump" site
        exit 1
    fi

    docker image prune -f >/dev/null
    echo "Deployed $IMAGE_TAG."
}

# Lets a test load the functions without starting a deploy.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
