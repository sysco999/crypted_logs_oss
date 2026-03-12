#!/bin/bash
set -Eeuo pipefail

COMPRESS_BIN="/home/heiro/3/crypted/compress_logs"
UPLOAD_BIN="/home/heiro/3/crypted/upload_logs"
DELETE_BIN="/home/heiro/3/crypted/delete_logs"

RUN_LOG="/var/log/cre-logs-pipeline.log"

log() {
  echo "[$(date '+%F %T')] $*" | tee -a "$RUN_LOG"
}

trap 'log "ERROR at line $LINENO: $BASH_COMMAND"' ERR

log "============================================================"
log "Pipeline started"

log "Running compress step"
"$COMPRESS_BIN"

log "Running upload step"
"$UPLOAD_BIN"

log "Running delete step"
"$DELETE_BIN"

log "Pipeline finished"
log "============================================================"