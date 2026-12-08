#!/bin/bash
# Checks the TLS certificate each hostname *actually serves* (not what cert-manager says it issued -- a
# renewed Secret is worthless if the server never loaded it, and a broken DNS-01 credential only shows up
# when the renewal window passes). Exits non-zero, listing the problems, if any host is unreachable or its
# certificate expires within WARN_DAYS.
#
#   HOSTS="a.example b.example:8443" WARN_DAYS=14 ./check_cert_expiry.sh
#
# Writes a Markdown report to $REPORT_FILE (default: cert_report.md) for the workflow to put in an issue.
set -u

HOSTS="${HOSTS:?set HOSTS to a space-separated list of host[:port]}"
WARN_DAYS="${WARN_DAYS:-14}"
REPORT_FILE="${REPORT_FILE:-cert_report.md}"

to_epoch() { # "Mar  8 11:49:50 2027 GMT" -> epoch seconds (GNU date, falling back to BSD date)
  date -u -d "$1" +%s 2>/dev/null || date -u -j -f "%b %e %T %Y %Z" "$1" +%s
}

now="$(date -u +%s)"
problems=0
{
  echo "| Host | Expires | Days left | Status |"
  echo "|---|---|---|---|"
} > "$REPORT_FILE"

for entry in $HOSTS; do
  host="${entry%%:*}"
  port="443"
  [ "$host" != "$entry" ] && port="${entry##*:}"

  handshake="$(echo | timeout 20 openssl s_client -connect "$host:$port" -servername "$host" 2>/dev/null)"
  end="$(printf '%s\n' "$handshake" | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)"
  # The server may send its certificate and then fail the handshake (s_client reports "Cipher is (NONE)"): that
  # isn't healthy either.
  if [ -z "$end" ] || ! printf '%s\n' "$handshake" | grep -qE 'Cipher is [A-Za-z0-9]'; then
    end=""
    echo "::error::$host:$port - could not complete a TLS handshake"
    echo "| $host:$port | ? | ? | ❌ unreachable / handshake failed |" >> "$REPORT_FILE"
    problems=$((problems + 1))
    continue
  fi

  days=$(( ($(to_epoch "$end") - now) / 86400 ))
  if [ "$days" -lt 0 ]; then
    status="❌ EXPIRED"
  elif [ "$days" -lt "$WARN_DAYS" ]; then
    status="⚠️ expires soon"
  else
    status="✅ ok"
  fi
  echo "$host:$port expires $end ($days days) $status"
  echo "| $host:$port | $end | $days | $status |" >> "$REPORT_FILE"
  case "$status" in ✅*) ;; *) echo "::error::$host:$port - certificate expires in $days days ($end)"; problems=$((problems + 1)) ;; esac
done

[ "$problems" -eq 0 ]
