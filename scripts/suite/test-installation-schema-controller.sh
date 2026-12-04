#!/usr/bin/env bash
# Invoked from the repository root by installation-schema.test.mjs.
set -Eeuo pipefail
HIVE_ROOT=$PWD
source scripts/suite/controller.sh
source scripts/suite/initialize.sh
source scripts/suite/migrate-native.sh
HIVE_CONFIG=${1:?Installation fixture path required}
HIVE_VERSION=0.1.0
hive_validate
