#!/bin/bash
set -Eeuo pipefail

ARCHIVE_ROOT="/home/heiro/cre-logs-archive"
QUARANTINE_ROOT="/home/heiro/cre-logs-quarantine"
STATE_ROOT="/var/lib/cre-logs-upload-state"

OSS_DEST_ROOT="oss://images/logs"
OSSUTIL_BIN="/usr/bin/ossutil"
OSSUTIL_CONFIG="${HOME}/.ossutilconfig"

RUN_LOG="/var/log/cre-logs-upload.log"
DRY_RUN=0

LOCK_FILE="/var/run/cre-logs-upload.lock"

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
  require_cmd mv
  require_cmd mkdir
  require_cmd flock
  require_cmd basename

  [[ -d "$ARCHIVE_ROOT" ]] || { log "ARCHIVE_ROOT not found: $ARCHIVE_ROOT"; exit 1; }
  [[ -x "$OSSUTIL_BIN" ]] || { log "ossutil not executable or not found: $OSSUTIL_BIN"; exit 1; }
  [[ -f "$OSSUTIL_CONFIG" ]] || { log "ossutil config not found: $OSSUTIL_CONFIG"; exit 1; }

  mkdir -p "$QUARANTINE_ROOT" "$STATE_ROOT"
  touch "$RUN_LOG"
}

resolve_folder_dir() {
  local root="$1" folder="$2"
  find "$root" -maxdepth 1 -mindepth 1 -type d -iname "$folder" -print -quit
}

quarantine_archive() {
  local folder="$1" archive_path="$2"

  local qdir="${QUARANTINE_ROOT}/${folder}"
  mkdir -p "$qdir"

  local base ts dest
  base="$(basename "$archive_path")"
  ts="$(date +%Y%m%d-%H%M%S)"
  dest="${qdir}/${base}"

  [[ -e "$dest" ]] && dest="${qdir}/${base}.failed-${ts}"

  if (( DRY_RUN == 1 )); then
    log "  [DRY] would quarantine: $archive_path -> $dest"
    return 0
  fi

  mv -- "$archive_path" "$dest"
  log "  moved to quarantine: $(basename "$dest")"
}

mark_success() {
  local folder="$1" archive_base="$2"
  local marker_dir="${STATE_ROOT}/${folder}"
  mkdir -p "$marker_dir"
  : > "${marker_dir}/${archive_base}.uploaded"
}

upload_archive() {
  local folder="$1" archive_path="$2"
  local archive_base dest out

  archive_base="$(basename "$archive_path")"
  dest="${OSS_DEST_ROOT}/${folder}/${archive_base}"

  if (( DRY_RUN == 1 )); then
    log "  [DRY] would upload: $archive_path -> $dest"
    log "  [DRY] would mark success for: $archive_base"
    return 0
  fi

  out="$("$OSSUTIL_BIN" --config-file "$OSSUTIL_CONFIG" cp "$archive_path" "$dest" 2>&1)" || {
    log "  ERROR: upload failed: $archive_base"
    log "  ERROR: $out"
    quarantine_archive "$folder" "$archive_path"
    return 1
  }

  mark_success "$folder" "$archive_base"
  log "  uploaded: $archive_base -> ${folder}/"
  return 0
}

main() {
  acquire_lock
  init

  log "============================================================"
  log "Compressed archive upload job started"
  log "ARCHIVE_ROOT     = $ARCHIVE_ROOT"
  log "QUARANTINE_ROOT  = $QUARANTINE_ROOT"
  log "STATE_ROOT       = $STATE_ROOT"
  log "OSS_DEST_ROOT    = $OSS_DEST_ROOT"
  log "DRY_RUN          = $DRY_RUN"
  log "============================================================"

  local total_candidates=0 total_uploaded=0 total_failed=0

  for folder in "${FOLDERS[@]}"; do
    local archive_dir
    archive_dir="$(resolve_folder_dir "$ARCHIVE_ROOT" "$folder" || true)"

    if [[ -z "${archive_dir:-}" || ! -d "$archive_dir" ]]; then
      log "Archive folder missing, skipping: ${ARCHIVE_ROOT}/${folder}"
      continue
    fi

    log ""
    log "Processing folder: $folder (resolved: $archive_dir)"

    local files=()
    mapfile -t files < <(find "$archive_dir" -maxdepth 1 -type f -iname "*.log.gz" -print | sort || true)

    if (( ${#files[@]} == 0 )); then
      log "  No .log.gz files found"
      continue
    fi

    for f in "${files[@]}"; do
      total_candidates=$((total_candidates + 1))
      if upload_archive "$folder" "$f"; then
        total_uploaded=$((total_uploaded + 1))
      else
        total_failed=$((total_failed + 1))
      fi
    done
  done

  log ""
  log "============================================================"
  log "Upload job finished"
  log "Candidate archives : $total_candidates"
  log "Uploaded           : $total_uploaded"
  log "Failed+Quarantined : $total_failed"
  log "============================================================"
}

main "$@"