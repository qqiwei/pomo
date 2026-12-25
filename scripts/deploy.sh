#!/bin/bash
# One-click local deploy for Pomo (macOS + iPhone).
#
# Usage:
#   ./scripts/deploy.sh
#
# Environment overrides:
#   IPHONE_UDID        Skip the device picker and use this UDID.
#   TEAM_ID            Apple Developer team ID (otherwise detected from the
#                      Apple Development signing certificate).
#   POMO_ENTITLEMENTS  Optional custom entitlements file for the Pomo app.
#                      Defaults to an empty temp entitlements file so local /
#                      free-team signing works (iCloud Drive folder sync still
#                      works through the Files picker).
#
# Security: no device UDID, team ID, personal path or account name is stored in
# this script. The UDID picker masks device identifiers in the UI.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
POMO_ENTITLEMENTS="${POMO_ENTITLEMENTS:-}"

usage() {
  awk 'NR > 1 { if ($0 ~ /^set -euo/) exit; sub(/^# ?/, ""); print }' "$0"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pomo-deploy.XXXXXX")"
chmod 700 "$WORK_DIR"
cleanup() { rm -rf "$WORK_DIR"; }
trap cleanup EXIT

# ---------------------------------------------------------------- team signing
detect_team_id() {
  local name cert
  for name in "Apple Development" "Apple Distribution" "Developer ID Application"; do
    cert="$(security find-certificate -c "$name" -p 2>/dev/null \
      | openssl x509 -noout -subject -nameopt sep_multiline 2>/dev/null \
      | sed -n 's/^[[:space:]]*OU=//p' | head -1 | tr -d '\r')"
    if [[ -n "$cert" ]]; then
      printf '%s\n' "$cert"
      return 0
    fi
  done
  return 1
}

TEAM_ID="${TEAM_ID:-}"
if [[ -z "$TEAM_ID" ]]; then
  TEAM_ID="$(detect_team_id || true)"
fi
if [[ -z "$TEAM_ID" ]]; then
  echo "error: no Apple signing certificate found." >&2
  echo "       Sign in to Xcode with your Apple ID, or run with TEAM_ID=XXXXXXXXXX." >&2
  exit 1
fi

if [[ -z "$POMO_ENTITLEMENTS" ]]; then
  POMO_ENTITLEMENTS="$WORK_DIR/empty.entitlements"
  cat > "$POMO_ENTITLEMENTS" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict/></plist>
PLIST
  chmod 600 "$POMO_ENTITLEMENTS"
fi

# --------------------------------------------------------------- device picker
# Lists physical devices reported by `xcrun xctrace list devices` (online and
# offline), excluding the Simulators section and placeholder Mac UDIDs.
list_physical_devices() {
  xcrun xctrace list devices 2>/dev/null | awk '
    /^== Simulators ==/ { exit }
    /^== / { section=$0; next }
    section == "" { next }
    {
      line=$0
      sub(/\r$/, "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (line == "") next
      if (!match(line, /\([0-9A-Fa-f-]+\)$/)) next
      udid = substr(line, RSTART + 1, RLENGTH - 2)
      if (length(udid) < 20) next
      if (udid ~ /^0+$/) next
      if (udid ~ /^00000000-/) next
      name = substr(line, 1, RSTART - 1)
      sub(/[[:space:]]+$/, "", name)
      sub(/[[:space:]]+\([^()]*\)$/, "", name)
      state = (section ~ /Offline/ ? "offline" : "online")
      printf "%s\t%s\t%s\n", name, udid, state
    }
  '
}

mask_udid() {
  printf '%s\n' "$1" | awk '{ if (length($0) > 12) print substr($0,1,8) "…" substr($0,length($0)-3); else print "…" }'
}

print_device_menu() {
  local devices="$1"
  local i=0 name udid state
  while IFS=$'\t' read -r name udid state; do
    [[ -z "$udid" ]] && continue
    i=$((i + 1))
    printf '%2d) %-24s %s  [%s]\n' "$i" "$name" "$(mask_udid "$udid")" "$state"
  done <<< "$devices"
}

pick_device() {
  local devices line number udid
  devices="$(list_physical_devices || true)"
  if [[ -z "$devices" ]]; then
    echo "error: no physical iPhone/iPad found." >&2
    echo "       Connect and unlock the device, trust this Mac, then retry." >&2
    exit 1
  fi

  if [[ -n "${IPHONE_UDID:-}" ]]; then
    printf '%s\n' "$IPHONE_UDID"
    return 0
  fi

  if command -v fzf >/dev/null 2>&1; then
    line="$(printf '%s\n' "$devices" \
      | awk -F'\t' '{ u=$2; printf "%s\t%-24s  %s…%s  [%s]\n", u, $1, substr(u,1,8), substr(u,length(u)-3), $3 }' \
      | fzf --delimiter='\t' --with-nth=2 --height=40% --reverse \
            --prompt='Select deployment device > ')"
    if [[ -z "$line" ]]; then
      echo "cancelled." >&2
      exit 130
    fi
    printf '%s\n' "$line" | cut -f1
    return 0
  fi

  # Fallback when fzf is not installed.
  echo "Select deployment device:"
  print_device_menu "$devices"
  printf 'Number: '
  IFS= read -r number || true
  if ! [[ "$number" =~ ^[0-9]+$ ]]; then
    echo "cancelled." >&2
    exit 130
  fi
  udid="$(printf '%s\n' "$devices" | sed -n "${number}p" | cut -f2)"
  if [[ -z "$udid" ]]; then
    echo "error: invalid selection" >&2
    exit 2
  fi
  printf '%s\n' "$udid"
}

IPHONE_UDID="$(pick_device)"
DEVICE_LABEL="$(printf '%s\n' "$(list_physical_devices || true)" \
  | awk -F'\t' -v u="$IPHONE_UDID" '$2 == u { print $1; exit }')"
[[ -z "$DEVICE_LABEL" ]] && DEVICE_LABEL="iPhone"
echo "==> Device: ${DEVICE_LABEL} ($(mask_udid "$IPHONE_UDID"))"

# ---------------------------------------------------------------- Pomo macOS
echo "==> [1/2] Building Pomo for macOS…"
MAC_ARCH="$(uname -m)"
cd "$REPO_DIR"
xcodebuild -project mac/Pomo.xcodeproj -scheme PomoMac -configuration Release \
  -destination "platform=macOS,arch=${MAC_ARCH}" \
  -derivedDataPath "$WORK_DIR/mac-dd" \
  DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Automatic \
  CODE_SIGN_ENTITLEMENTS="$POMO_ENTITLEMENTS" -allowProvisioningUpdates \
  build -quiet

MAC_APP_DIR="/Applications"
if [[ ! -w "$MAC_APP_DIR" ]]; then
  MAC_APP_DIR="$HOME/Applications"
  mkdir -p "$MAC_APP_DIR"
fi
pkill -x Pomo 2>/dev/null || true
rm -rf "$MAC_APP_DIR/Pomo.app"
cp -R "$WORK_DIR/mac-dd/Build/Products/Release/Pomo.app" "$MAC_APP_DIR/Pomo.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$MAC_APP_DIR/Pomo.app" >/dev/null 2>&1 || true
open -a "$MAC_APP_DIR/Pomo.app"
echo "    Installed to $MAC_APP_DIR/Pomo.app and launched."

# ----------------------------------------------------------------- Pomo iOS
echo "==> [2/2] Building & installing Pomo for iPhone…"
xcodebuild -project iphone/Pomo.xcodeproj -scheme Pomo -configuration Release \
  -destination "id=$IPHONE_UDID" -derivedDataPath "$WORK_DIR/ios-dd" \
  DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Automatic \
  CODE_SIGN_ENTITLEMENTS="$POMO_ENTITLEMENTS" -allowProvisioningUpdates \
  build -quiet
xcrun devicectl device install app --device "$IPHONE_UDID" \
  "$WORK_DIR/ios-dd/Build/Products/Release-iphoneos/Pomo.app" >/dev/null
echo "    Pomo installed."

# --------------------------------------------------------------------- launch
echo "==> Launching Pomo on iPhone (unlock the device if launch fails)…"
if ! xcrun devicectl device process launch --terminate-existing \
    --device "$IPHONE_UDID" com.qqiwei.pomo.ios >/dev/null 2>&1; then
  echo "    Could not launch Pomo (device locked?). Unlock it and run:"
  echo "    xcrun devicectl device process launch --terminate-existing --device $IPHONE_UDID com.qqiwei.pomo.ios"
fi

echo "Done. Pomo (macOS + iPhone) deployed."
