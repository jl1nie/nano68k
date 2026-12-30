#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export TB=tb_restart
for path in m0 cpu; do
  echo "Restart tests on $path"
  "./check-$path.sh" "$1"
  "./check-$path.sh" "$1" -gprotect=true
  "./check-$path.sh" "$1" -gfetch=true
  "./check-$path.sh" "$1" -gmovem=true
  "./check-$path.sh" "$1" -gdiscard=true
  "./check-$path.sh" "$1" -gnested=true
done
