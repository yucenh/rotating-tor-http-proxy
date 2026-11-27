#!/bin/bash
set -euo pipefail

BOM=$(
   echo "alpine-$(cat /etc/alpine-release)"
   apk list --installed 2>&1 |
      grep -E '^(bash|curl|haproxy|privoxy|sed|tor)-' |
      awk '{print $1}' |
      sed -E 's/-r[0-9]+$//' |
      sort
)

# Normalize newlines to single spaces without trailing whitespace
echo "${BOM}" | tr '\n' ' ' | xargs
