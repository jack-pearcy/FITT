#!/usr/bin/env bash
# Exercises the functions of deploy.sh against the LOCAL compose stack. It cannot
# run a whole deploy, which needs the registry and the server, so it checks the
# parts that protect the data: the dump, the pruning, the health wait and the
# compose file check.
#
# Usage, from the repository root, with the local stack up and healthy
# (docker compose up -d mysql backend):
#
#   bash deploy/test-deploy.sh "$PWD" "$(mktemp -d)"
#
# Read the output: every case prints what it saw, and the expected values are in
# the comments beside it. It stops the local backend and database as it goes,
# and deletes nothing: everything it writes goes under the work directory.
#
# The site check cases (9 to 11) start the backend again and run caddy from the
# local compose file (built on first use) with overrides written to the work
# directory: DOMAIN=localhost, and only 127.0.0.1:SITE_TEST_PORT (default 8443)
# published, never host port 80 or 443. They leave caddy stopped with that test
# setup; "docker compose up -d caddy" puts the normal one back.
REPO="$1"
WORK="$2"
cd "$REPO" || exit 2

export DEPLOY_DIR="$REPO" COMPOSE_FILE=docker-compose.yml BACKUP_DIR="$WORK/backups"
export KEEP_BACKUPS=3 HEALTH_TIMEOUT_SECONDS=30
mkdir -p "$BACKUP_DIR" "$WORK/compose"

source deploy/deploy.sh
# deploy.sh turns on exit-on-error. Here a failing case is the point.
set +e

echo "--- 1. dump of a running database"
# Expect rc=0, a path, mode 600, more than ten tables, and no .partial file.
out="$( backup_database abcdef0123456789 )"; echo "rc=$?"
file="$(printf '%s\n' "$out" | sed -n 's/^Database dumped: \(.*\) (.*/\1/p')"
echo "file: $(basename "$file")"
echo "mode: $(stat -c %a "$file" 2>/dev/null || stat -f %Lp "$file")"
echo "tables in dump: $(gzip -dc "$file" | grep -c '^CREATE TABLE')"
echo "partial files left: $(ls "$BACKUP_DIR" | grep -c partial)"
mv "$file" "$WORK/first-dump.sql.gz"

echo "--- 2. old dumps are pruned to KEEP_BACKUPS=3"
# Expect 3 files left, both real dumps among them, none of the four oldest.
for i in 1 2 3 4 5; do
    touch -t "2026010${i}0000" "$BACKUP_DIR/pre-deploy-2026010${i}T000000Z-old.sql.gz"
done
( backup_database first ) >/dev/null
sleep 1
( backup_database second ) >/dev/null
echo "files left: $(ls "$BACKUP_DIR" | wc -l | tr -d ' ')"
echo "newest two are the real dumps: $(ls -1t "$BACKUP_DIR" | head -2 | grep -c -E 'first|second')"
echo "oldest four fakes still there: $(ls "$BACKUP_DIR" | grep -c -E '0101T|0102T|0103T|0104T')"

echo "--- 3. health wait on a healthy backend"
# Expect rc=0.
( wait_for_backend ); echo "rc=$?"

echo "--- 4. health wait on a stopped backend"
# Expect rc=1, at once and not after the timeout.
docker compose stop backend >/dev/null 2>&1
( wait_for_backend ); echo "rc=$?"

echo "--- 5. dump when the database is stopped"
# Expect rc=1 and no new file: deploying over a database that cannot be dumped is refused.
before="$(ls "$BACKUP_DIR" | wc -l | tr -d ' ')"
docker compose stop mysql >/dev/null 2>&1
( backup_database x ); echo "rc=$?"
echo "new files written: $(( $(ls "$BACKUP_DIR" | wc -l | tr -d ' ') - before ))"

echo "--- 6. a broken incoming compose file is refused and the live one kept"
# Expect rc=1, the live file unchanged, and no previous copy.
cp docker-compose.prod.yml "$WORK/compose/docker-compose.prod.yml"
cp docker-compose.prod.yml "$WORK/compose/reference.yml"
printf 'services:\n  backend:\n    image: [not, valid\n' > "$WORK/compose/docker-compose.prod.yml.new"
( cd "$WORK/compose" && COMPOSE_FILE=docker-compose.prod.yml install_compose_file ) >/dev/null 2>&1; echo "rc=$?"
cmp -s "$WORK/compose/docker-compose.prod.yml" "$WORK/compose/reference.yml" && echo "live file unchanged"
[[ -f "$WORK/compose/docker-compose.prod.yml.previous" ]] || echo "no previous copy was made"

echo "--- 6b. a valid incoming compose file is installed and the old one kept"
# Expect rc=0 and all three lines.
{ cat docker-compose.prod.yml; echo; echo "# marker"; } > "$WORK/compose/docker-compose.prod.yml.new"
( cd "$WORK/compose" && COMPOSE_FILE=docker-compose.prod.yml IMAGE_OWNER=o IMAGE_TAG=t install_compose_file ) 2>/dev/null; echo "rc=$?"
grep -q '^# marker' "$WORK/compose/docker-compose.prod.yml" && echo "new file is live"
cmp -s "$WORK/compose/docker-compose.prod.yml.previous" "$WORK/compose/reference.yml" && echo "previous copy kept"
[[ -f "$WORK/compose/docker-compose.prod.yml.new" ]] || echo "incoming file consumed"

echo "--- 8. a dump that fails part way leaves no file behind"
# Expect rc=1 and no new file, twice.
docker compose start mysql >/dev/null 2>&1
for i in $(seq 1 30); do docker compose ps mysql --format '{{.Status}}' | grep -q '(healthy)' && break; sleep 2; done
before="$(ls "$BACKUP_DIR" | wc -l | tr -d ' ')"
(
    # Stands in for a mysqldump that dies half way: some output, then a failure.
    compose() { if [[ "$1" == exec ]]; then echo "-- partial"; return 3; else docker compose -f "$COMPOSE_FILE" "$@"; fi; }
    backup_database broken
); echo "rc=$?"
echo "new files written: $(( $(ls "$BACKUP_DIR" | wc -l | tr -d ' ') - before ))"
(
    # Stands in for a dump that exits 0 but was cut short before its last line.
    compose() { if [[ "$1" == exec ]]; then echo "-- no final line"; else docker compose -f "$COMPOSE_FILE" "$@"; fi; }
    backup_database short
); echo "rc=$?"
echo "new files written: $(( $(ls "$BACKUP_DIR" | wc -l | tr -d ' ') - before ))"

echo "--- 7. main refuses a tag that is not a commit SHA, and a missing token"
# Expect one refusal for each, and nothing else.
( IMAGE_TAG='latest; echo pwned' GHCR_TOKEN=x GHCR_ACTOR=x main ) 2>&1 | tail -1
( unset GHCR_TOKEN; IMAGE_TAG="$(printf 'a%.0s' $(seq 1 40))" GHCR_ACTOR=x main ) 2>&1 | tail -1 | sed 's/^.*GHCR_TOKEN: /GHCR_TOKEN: /'

# The site check reads DOMAIN from .env in the current directory, so these cases
# run it from $WORK/site, which holds a test .env with nothing else in it. curl
# is sent to the published test port with --connect-to, so the URL and the
# certificate name stay "localhost"; --insecure accepts Caddy's internal CA.
SITE_TEST_PORT="${SITE_TEST_PORT:-8443}"
mkdir -p "$WORK/site"
printf 'DOMAIN=localhost\n' > "$WORK/site/.env"
cat > "$WORK/site/caddy-local.yml" <<EOF
services:
  caddy:
    ports: !override
      - "127.0.0.1:$SITE_TEST_PORT:443"
    environment:
      DOMAIN: localhost
EOF
# The site block is never closed, so Caddy refuses to start.
printf 'localhost {\n\trespond "unused"\n' > "$WORK/site/Caddyfile.broken"
cat > "$WORK/site/caddy-broken.yml" <<EOF
services:
  caddy:
    volumes:
      - $WORK/site/Caddyfile.broken:/etc/caddy/Caddyfile:ro
EOF
site_compose() { docker compose -f docker-compose.yml -f "$WORK/site/caddy-local.yml" "$@"; }
# Stopped however the script ends, so a stop between cases 10 and 11 cannot
# leave the broken Caddyfile restarting in a loop. INT and TERM exit, so the
# EXIT trap cleans up once and no later case starts caddy again.
trap 'docker compose stop caddy >/dev/null 2>&1 || true' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
export SITE_CURL_OPTS="--insecure --connect-to localhost:443:127.0.0.1:$SITE_TEST_PORT"

echo "--- 8b. DOMAIN read the way Compose reads it"
# Expect [x.example] three times, then []: quotes come off, a missing line is empty.
mkdir -p "$WORK/domain"
for line in 'DOMAIN=x.example' 'DOMAIN="x.example"' "DOMAIN='x.example'" 'OTHER=1'; do
    printf '%s\n' "$line" > "$WORK/domain/.env"
    ( cd "$WORK/domain" && echo "[$(site_domain)]" )
done

echo "--- 8c. DOMAIN survives a hand-edited line"
# Expect [x.example] eight times, then [x.example #keep] twice, then [] twice.
# A Windows line ending, spaces after the value and a comment after it all come
# off. A # inside quotes is part of the value, and so is all the rest there.
for line in 'DOMAIN=x.example\r' 'DOMAIN="x.example"\r' 'DOMAIN=x.example   ' 'DOMAIN=x.example\t' \
    'DOMAIN=x.example # prod' 'DOMAIN=x.example\t# prod\r' 'DOMAIN="x.example" # prod' "DOMAIN='x.example'  # prod" \
    'DOMAIN="x.example #keep"' "DOMAIN='x.example #keep'\\r" 'DOMAIN= # none yet' 'DOMAIN=\r'; do
    # The line is the printf format here, so \r and \t become the real bytes.
    # shellcheck disable=SC2059
    printf "$line\n" > "$WORK/domain/.env"
    ( cd "$WORK/domain" && echo "[$(site_domain)]" )
done

echo "--- 8f. the last DOMAIN line wins, and export or a blank before it is fine"
# Expect [b.example], then [x.example] twice. Compose takes the last of two
# lines, so Caddy serves that one, and it reads "export DOMAIN=" like "DOMAIN=".
printf 'DOMAIN=a.example\nOTHER=1\nDOMAIN=b.example\n' > "$WORK/domain/.env"
( cd "$WORK/domain" && echo "[$(site_domain)]" )
for line in 'export DOMAIN=x.example' '  DOMAIN=x.example'; do
    printf '%s\n' "$line" > "$WORK/domain/.env"
    ( cd "$WORK/domain" && echo "[$(site_domain)]" )
done

echo "--- 8d. main refuses a missing or empty DOMAIN before anything changes"
# Expect the "DOMAIN is not set" line and rc=1 three times, and never "docker
# was called": the check comes before the registry login.
for line in 'OTHER=1' 'DOMAIN=' 'DOMAIN=""'; do
    printf '%s\n' "$line" > "$WORK/domain/.env"
    (
        docker() { echo "docker was called"; return 1; }
        DEPLOY_DIR="$WORK/domain" IMAGE_TAG="$(printf 'a%.0s' $(seq 1 40))" GHCR_TOKEN=x GHCR_ACTOR=x main
    ) 2>&1; echo "rc=$?"
done

echo "--- 8e. the SITE_CURL_OPTS notice does not print the options"
# Expect rc=0, one notice line, and 0 lines with the option value. curl is
# replaced so this case needs no running stack.
out="$(
    curl() { return 0; }
    cd "$WORK/site" && SITE_CURL_OPTS="--header X-Probe:value-kept-out-of-the-log" wait_for_site 2>&1
)"; echo "rc=$?"
echo "notice lines: $(printf '%s\n' "$out" | grep -c '^Note: SITE_CURL_OPTS is set')"
echo "lines with the option value: $(printf '%s\n' "$out" | grep -c -e 'value-kept-out-of-the-log' -e '--header')"

echo "--- 9. site check on a healthy stack"
# Expect "backend healthy", then the "Note: SITE_CURL_OPTS is set" line, a pass
# line for /api/health and /, and rc=0.
docker compose start mysql backend >/dev/null 2>&1
( HEALTH_TIMEOUT_SECONDS=240 wait_for_backend >/dev/null ) && echo "backend healthy"
site_compose up -d --no-deps caddy >/dev/null 2>&1
( cd "$WORK/site" && SITE_TIMEOUT_SECONDS=60 wait_for_site ); echo "rc=$?"

echo "--- 10. site check with a broken Caddyfile"
# Expect caddy restarting or exited, then rc=1 after about 20 seconds and
# well under 40.
site_compose -f "$WORK/site/caddy-broken.yml" up -d --no-deps caddy >/dev/null 2>&1
sleep 3
echo "caddy state: $(site_compose ps --all caddy --format '{{.State}}')"
began=$SECONDS
( cd "$WORK/site" && SITE_TIMEOUT_SECONDS=20 wait_for_site ) 2>/dev/null; echo "rc=$?"
echo "seconds taken: $((SECONDS - began))"

echo "--- 11. site check with caddy stopped, and the report names the site check"
# Expect rc=1, a first line about the site check through Caddy (not the backend),
# a report file of mode 600 in the work directory that holds Caddy lines, and the
# default reason still naming the backend.
site_compose up -d --no-deps caddy >/dev/null 2>&1
docker compose stop caddy >/dev/null 2>&1
( cd "$WORK/site" && SITE_TIMEOUT_SECONDS=5 wait_for_site ) 2>/dev/null; echo "rc=$?"
( DEPLOY_DIR="$WORK" report_failure prev dump site ) 2>&1 | head -1
report="$(ls -1t "$WORK"/deploy-failure-*.log | head -1)"
echo "report in work directory: $([[ "$report" == "$WORK"/* ]] && echo yes || echo no)"
echo "report mode: $(stat -c %a "$report" 2>/dev/null || stat -f %Lp "$report")"
echo "report has caddy lines: $(grep -c '^caddy' "$report")"
( DEPLOY_DIR="$WORK" report_failure prev dump ) 2>&1 | head -1
