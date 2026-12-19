#!/usr/bin/env bash
set -euo pipefail

cd `dirname "$0"`
./buildIso.sh
./result2Device.sh
