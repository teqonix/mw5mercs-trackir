#!/usr/bin/env bash
set -euo pipefail

# Build a release archive: dist/mw5mercs-trackir-<version>.zip
# Fetches the most recent upstream UE4SS-RE/RE-UE4SS release binaries and
# layers this repository's MW5HeadTrack mod and configuration on top.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UPSTREAM_REPO="UE4SS-RE/RE-UE4SS"
UE4SS_TAG="${UE4SS_TAG:-experimental-latest}"
OUTPUT_DIR="${OUTPUT_DIR:-${SCRIPT_DIR}/dist}"
UE4SS_ZIP_LOCAL=""
TRACKBRIDGE_PATH=""
VERSION=""

usage() {
  cat <<'EOF'
Usage: build-release.sh [OPTIONS] [VERSION]

Builds dist/mw5mercs-trackir-<VERSION>.zip by downloading the latest upstream
UE4SS-RE/RE-UE4SS release zip and layering this repository's overlay on top.

Arguments:
  VERSION                     Release version number (e.g. 1.0.2).
                              Defaults to the current git tag/describe.

Options:
  -t, --ue4ss-tag TAG         Upstream RE-UE4SS release tag to fetch
                              (default: experimental-latest; use "latest" for
                              latest stable release).
  -z, --ue4ss-zip PATH        Use a local UE4SS zip instead of downloading.
  -b, --trackbridge PATH      Path to compiled trackbridge.dll to bundle into
                              ue4ss/Mods/MW5HeadTrack/trackbridge.dll.
  -o, --output-dir DIR        Output directory for the generated zip
                              (default: ./dist).
  -h, --help                  Show this help message.

Environment:
  GITHUB_TOKEN                Optional GitHub token to avoid API rate limits.
  UE4SS_TAG                   Same as --ue4ss-tag.
  OUTPUT_DIR                  Same as --output-dir.
EOF
}

log() {
  printf '[build-release] %s\n' "$*"
}

warn() {
  printf '[build-release] WARNING: %s\n' "$*" >&2
}

die() {
  printf '[build-release] ERROR: %s\n' "$*" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -t|--ue4ss-tag)
      [[ $# -ge 2 ]] || die "Missing value for $1"
      UE4SS_TAG="$2"
      shift 2
      ;;
    -z|--ue4ss-zip)
      [[ $# -ge 2 ]] || die "Missing value for $1"
      UE4SS_ZIP_LOCAL="$2"
      shift 2
      ;;
    -b|--trackbridge)
      [[ $# -ge 2 ]] || die "Missing value for $1"
      TRACKBRIDGE_PATH="$2"
      shift 2
      ;;
    -o|--output-dir)
      [[ $# -ge 2 ]] || die "Missing value for $1"
      OUTPUT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      die "Unknown option: $1 (use --help for usage)"
      ;;
    *)
      if [[ -z "${VERSION}" ]]; then
        VERSION="$1"
      else
        die "Unexpected positional argument: $1"
      fi
      shift
      ;;
  esac
done

# Determine version number if not provided
if [[ -z "${VERSION}" ]]; then
  if git -C "${SCRIPT_DIR}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    VERSION="$(git -C "${SCRIPT_DIR}" describe --tags --exact-match 2>/dev/null \
      || git -C "${SCRIPT_DIR}" describe --tags --always 2>/dev/null \
      || echo "0.0.0-dev")"
    VERSION="${VERSION#v}"
  else
    die "VERSION argument is required outside a git repository."
  fi
fi

# Verify required tools
command -v unzip >/dev/null 2>&1 || die "unzip is required."
if [[ -z "${UE4SS_ZIP_LOCAL}" ]]; then
  command -v curl >/dev/null 2>&1 || die "curl is required to fetch upstream UE4SS."
  if ! command -v jq >/dev/null 2>&1 && ! command -v python3 >/dev/null 2>&1; then
    die "jq or python3 is required to parse the GitHub Releases API response."
  fi
fi
if ! command -v zip >/dev/null 2>&1 && ! command -v python3 >/dev/null 2>&1; then
  die "zip or python3 is required to create the output archive."
fi

WORK_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

STAGE_DIR="${WORK_DIR}/stage"
mkdir -p "${STAGE_DIR}" "${OUTPUT_DIR}"
OUTPUT_DIR="$(cd "${OUTPUT_DIR}" && pwd)"

# Step 1: Obtain upstream UE4SS zip
UE4SS_ZIP="${WORK_DIR}/ue4ss-upstream.zip"
if [[ -n "${UE4SS_ZIP_LOCAL}" ]]; then
  [[ -f "${UE4SS_ZIP_LOCAL}" ]] || die "Local UE4SS zip not found: ${UE4SS_ZIP_LOCAL}"
  log "Using local UE4SS archive: ${UE4SS_ZIP_LOCAL}"
  cp "${UE4SS_ZIP_LOCAL}" "${UE4SS_ZIP}"
else
  if [[ "${UE4SS_TAG}" == "latest" ]]; then
    API_URL="https://api.github.com/repos/${UPSTREAM_REPO}/releases/latest"
  else
    API_URL="https://api.github.com/repos/${UPSTREAM_REPO}/releases/tags/${UE4SS_TAG}"
  fi

  log "Querying ${API_URL} ..."
  CURL_HEADERS=(
    -H "Accept: application/vnd.github+json"
    -H "X-GitHub-Api-Version: 2022-11-28"
    -H "User-Agent: mw5mercs-trackir-release-builder"
  )
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    CURL_HEADERS+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
  fi

  RELEASE_JSON="${WORK_DIR}/release.json"
  curl -fsSL "${CURL_HEADERS[@]}" "${API_URL}" -o "${RELEASE_JSON}" \
    || die "Failed to fetch release metadata from ${API_URL}"

  # Pick the standard UE4SS_v*.zip asset (excluding zDEV/zCustom/zMap/zSymbols builds)
  if command -v jq >/dev/null 2>&1; then
    ASSET_INFO="$(jq -r '
      (
        [.assets[] | select(.name | test("^UE4SS_v.*\\.zip$")) | select(.name | test("^(zDEV|zCustom|zMap|zSymbols)"; "i") | not)]
        + [.assets[] | select(.name | test("\\.zip$")) | select(.name | test("^(zDEV|zCustom|zMap|zSymbols)"; "i") | not)]
      )
      | first
      | if . then "\(.name)\t\(.browser_download_url)" else empty end
    ' "${RELEASE_JSON}")"
  else
    ASSET_INFO="$(python3 - "${RELEASE_JSON}" <<'PY'
import json, re, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    data = json.load(f)
assets = data.get("assets", [])
exclude = re.compile(r"^(zDEV|zCustom|zMap|zSymbols)", re.IGNORECASE)
preferred = [a for a in assets if re.match(r"^UE4SS_v.*\.zip$", a["name"]) and not exclude.match(a["name"])]
fallback = [a for a in assets if a["name"].endswith(".zip") and not exclude.match(a["name"])]
pick = (preferred or fallback or [None])[0]
if pick:
    print(f"{pick['name']}\t{pick['browser_download_url']}")
PY
)"
  fi

  [[ -n "${ASSET_INFO}" ]] || die "Could not find a suitable UE4SS .zip asset in release '${UE4SS_TAG}'."
  ASSET_NAME="${ASSET_INFO%%$'\t'*}"
  ASSET_URL="${ASSET_INFO#*$'\t'}"

  log "Downloading upstream asset: ${ASSET_NAME}"
  curl -fL --progress-bar "${CURL_HEADERS[@]}" "${ASSET_URL}" -o "${UE4SS_ZIP}" \
    || die "Failed to download ${ASSET_URL}"
fi

# Step 2: Extract upstream UE4SS binaries into staging directory
log "Extracting upstream UE4SS binaries..."
unzip -q -o "${UE4SS_ZIP}" -d "${STAGE_DIR}"

if [[ ! -d "${STAGE_DIR}/ue4ss" ]]; then
  warn "Expected 'ue4ss/' directory not found at root of upstream zip; proceeding with overlay."
  mkdir -p "${STAGE_DIR}/ue4ss"
fi

# Step 3: Layer repository overlay on top of upstream UE4SS
log "Layering mw5mercs-trackir overlay..."
cp -a "${SCRIPT_DIR}/ue4ss/." "${STAGE_DIR}/ue4ss/"

# Remove any local runtime logs or macOS metadata that might have been copied
find "${STAGE_DIR}" \( -name '*.log' -o -name '.DS_Store' \) -delete

# Include repository license files at the archive root
for doc in LICENSE.txt UE4SS-LICENSE.txt; do
  if [[ -f "${SCRIPT_DIR}/${doc}" ]]; then
    cp -f "${SCRIPT_DIR}/${doc}" "${STAGE_DIR}/${doc}"
  fi
done

# Step 4: Bundle trackbridge.dll if supplied via flag or present in working tree
DEST_DLL="${STAGE_DIR}/ue4ss/Mods/MW5HeadTrack/trackbridge.dll"
if [[ -n "${TRACKBRIDGE_PATH}" ]]; then
  [[ -f "${TRACKBRIDGE_PATH}" ]] || die "trackbridge.dll not found at: ${TRACKBRIDGE_PATH}"
  log "Bundling trackbridge.dll from ${TRACKBRIDGE_PATH}"
  cp -f "${TRACKBRIDGE_PATH}" "${DEST_DLL}"
elif [[ ! -f "${DEST_DLL}" ]]; then
  warn "trackbridge.dll not found in ue4ss/Mods/MW5HeadTrack/."
  warn "Pass --trackbridge <path/to/trackbridge.dll> or place it in ue4ss/Mods/MW5HeadTrack/ to include it in the release."
fi

# Step 5: Package the final release zip
OUTPUT_ZIP="${OUTPUT_DIR}/mw5mercs-trackir-${VERSION}.zip"
rm -f "${OUTPUT_ZIP}"

log "Creating ${OUTPUT_ZIP} ..."
if command -v zip >/dev/null 2>&1; then
  (
    cd "${STAGE_DIR}"
    zip -q -r -9 "${OUTPUT_ZIP}" .
  )
else
  python3 - "${STAGE_DIR}" "${OUTPUT_ZIP}" <<'PY'
import os, sys, zipfile
stage_dir, out_zip = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
    for root, dirs, files in os.walk(stage_dir):
        dirs.sort()
        files.sort()
        for name in files:
            full_path = os.path.join(root, name)
            rel_path = os.path.relpath(full_path, stage_dir)
            zf.write(full_path, rel_path)
PY
fi

log "Done: ${OUTPUT_ZIP}"
