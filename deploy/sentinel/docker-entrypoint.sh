#!/bin/sh
set -eu

: "${SENTINEL_DASHBOARD_USERNAME:?SENTINEL_DASHBOARD_USERNAME must be set}"
: "${SENTINEL_DASHBOARD_PASSWORD:?SENTINEL_DASHBOARD_PASSWORD must be set}"

case "$SENTINEL_DASHBOARD_PASSWORD" in
    sentinel)
        printf '%s\n' 'SENTINEL_DASHBOARD_PASSWORD must not use the Sentinel default' >&2
        exit 1
        ;;
    replace-with*)
        printf '%s\n' 'SENTINEL_DASHBOARD_PASSWORD still contains a .env.example placeholder' >&2
        exit 1
        ;;
esac

set -- java ${JAVA_OPTS:-} \
    "-Dauth.username=$SENTINEL_DASHBOARD_USERNAME" \
    "-Dauth.password=$SENTINEL_DASHBOARD_PASSWORD" \
    -jar /opt/sentinel/sentinel-dashboard.jar
exec "$@"
