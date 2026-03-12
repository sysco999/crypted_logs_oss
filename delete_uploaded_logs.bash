#!/bin/bash
set -Eeuo pipefail

LOGS_ROOT="/home/heiro/cre-logs"
ARCHIVE_ROOT="/home/heiro/cre-logs-archive"
STATE_ROOT="/var/lib/cre-logs-upload-state"
RUN_LOG="/var/log/cre-logs-delete.log"
DRY_RUN=0

LOCK_FILE="/var/run/cre-logs-delete.lock"

FOLDERS=(
  "apsara-costumer"
  "billing"
  "cloud-adapter"
  "customer"
  "flyway"
  "ingateway"
  "component"
)

log() { echo "[$(date '+%F %T')] $*" | tee -a "$RUN_LOG"; }
trap 'log "ERROR at line $LINENO: $BASH_COMMAND"' ERR

require_cmd() { command -v "$1" >/dev/null 2>&1 || { log "Missing command: $1"; exit 1; }; }

acquire_lock() {
  exec 9>"$LOCK_FILE"
  flock -n 9 || { log "Another instance is running (lock: $LOCK_FILE)"; exit 1; }
}

init() {
  require_cmd find
  require_cmd sort
  require_cmd rm
  require_cmd mkdir
  require_cmd flock
  require_cmd sed
  require_cmd basename

  [[ -d "$LOGS_ROOT" ]] || { log "LOGS_ROOT not found: $LOGS_ROOT"; exit 1; }
  [[ -d "$ARCHIVE_ROOT" ]] || { log "ARCHIVE_ROOT not found: $ARCHIVE_ROOT"; exit 1; }
  [[ -d "$STATE_ROOT" ]] || mkdir -p "$STATE_ROOT"

  touch "$RUN_LOG"
}

resolve_folder_dir() {
  local root="$1" folder="$2"
  find "$root" -maxdepth 1 -mindepth 1 -type d -iname "$folder" -print -quit
}

delete_pair() {
  local folder="$1" marker_path="$2"
  local marker_base archive_base archive_path original_base original_path

  marker_base="$(basename "$marker_path")"
  archive_base="${marker_base%.uploaded}"

  archive_path="${ARCHIVE_ROOT}/${folder}/${archive_base}"
  original_base="$(echo "$archive_base" | sed -E 's/_ip_.*\.log\.gz$/.log/')"
  original_path="${LOGS_ROOT}/${folder}/${original_base}"

  if (( DRY_RUN == 1 )); then
    log "  [DRY] would delete archive : $archive_path"
    log "  [DRY] would delete original: $original_path"
    log "  [DRY] would delete marker  : $marker_path"
    return 0
  fi

  [[ -f "$archive_path" ]] && rm -f -- "$archive_path"
  [[ -f "$original_path" ]] && rm -f -- "$original_path"
  rm -f -- "$marker_path"

  log "  deleted archive : $(basename "$archive_path")"
  log "  deleted original: $(basename "$original_path")"
}

main() {
  acquire_lock
  init

  log "============================================================"
  log "Delete uploaded logs job started"
  log "LOGS_ROOT     = $LOGS_ROOT"
  log "ARCHIVE_ROOT  = $ARCHIVE_ROOT"
  log "STATE_ROOT    = $STATE_ROOT"
  log "DRY_RUN       = $DRY_RUN"
  log "============================================================"

  local total_markers=0 total_deleted=0

  for folder in "${FOLDERS[@]}"; do
    local marker_dir
    marker_dir="$(resolve_folder_dir "$STATE_ROOT" "$folder" || true)"

    if [[ -z "${marker_dir:-}" || ! -d "$marker_dir" ]]; then
      log "State folder missing, skipping: ${STATE_ROOT}/${folder}"
      continue
    fi

    log ""
    log "Processing state folder: $folder (resolved: $marker_dir)"

    local markers=()
    mapfile -t markers < <(find "$marker_dir" -maxdepth 1 -type f -iname "*.uploaded" -print | sort || true)

    if (( ${#markers[@]} == 0 )); then
      log "  No success markers found"
      continue
    fi

    for m in "${markers[@]}"; do
      total_markers=$((total_markers + 1))
      delete_pair "$folder" "$m"
      total_deleted=$((total_deleted + 1))
    done
  done

  log ""
  log "============================================================"
  log "Delete job finished"
  log "Markers processed : $total_markers"
  log "Delete operations : $total_deleted"
  log "============================================================"
}

main "$@"