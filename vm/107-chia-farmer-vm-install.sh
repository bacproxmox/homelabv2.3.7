#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../utils/logging.sh"
start_log "vm-107-chia-farmer"
source "$SCRIPT_DIR/../lib/vm-cloudinit-common.sh"
create_ubuntu_vm 107 "chia-farmer" "192.168.50.107/24" 16384 6 320G "yes" "none"
