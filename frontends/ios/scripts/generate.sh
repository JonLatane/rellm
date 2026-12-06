#!/usr/bin/env bash
#
# Builds the Xcode project for one white-label brand.
#
#   scripts/generate.sh [brand]              # brand = a directory under Brands/ (default: $BRAND, else "rellm")
#   scripts/generate.sh [brand] --assets-only   # only write Generated/ (no XcodeGen; works without a Mac)
#
# A brand directory holds:
#   brand.xcconfig   app name, bundle ID, server host, version   (see Brands/rellm/brand.xcconfig)
#   AppIcon.png      1024x1024 PNG, opaque (no transparency) -- the App Store rejects icons with an alpha channel
#   Logo.png         optional: square PNG, at least 512x512, transparent background is fine -- the launch screen's logo
#                    and the stand-in for the server's own logo until it has been downloaded. Without one, AppIcon.png
#                    is the logo too.
# Either may be a symlink: the brands in this repo link to their artwork in docs/branding, its one source.
#
# Writes (all git-ignored):
#   Generated/Brand.xcconfig   the brand's settings
#   Generated/Brand.xcassets   AppIcon, BrandLogo and LaunchBackground
# then runs `xcodegen` to produce Rellm.xcodeproj.
set -euo pipefail

brand=""
assets_only=false
for arg in "$@"; do
  case "$arg" in
    --assets-only) assets_only=true ;;
    -*) echo "unknown option: $arg" >&2; exit 2 ;;
    *) brand="$arg" ;;
  esac
done
brand="${brand:-${BRAND:-rellm}}"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
die() { echo "error: $*" >&2; exit 1; }

[[ "$brand" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "brand names are lower-case letters, digits, - and _ (got '$brand')"
brand_dir="$root/Brands/$brand"
[[ -d "$brand_dir" ]] || die "no such brand: Brands/$brand (available: $(ls "$root/Brands" | tr '\n' ' '))"
for required in brand.xcconfig AppIcon.png; do
  [[ -f "$brand_dir/$required" ]] || die "Brands/$brand/$required is missing (or is a symlink to a file that isn't there)"
done
logo="$brand_dir/Logo.png"
if [[ ! -e "$logo" ]]; then
  [[ -L "$logo" ]] && die "Brands/$brand/Logo.png is a symlink to a file that isn't there"
  logo="$brand_dir/AppIcon.png"
fi

# --- brand.xcconfig -----------------------------------------------------------------------------------------------
setting() { # value of an active (non-commented) `KEY = value` line
  sed -n -E "s|^[[:space:]]*$1[[:space:]]*=[[:space:]]*([^/[:space:]][^[:space:]]*(.*[^[:space:]])?)[[:space:]]*(//.*)?$|\1|p" \
    "$brand_dir/brand.xcconfig" | tail -n 1
}
for key in BRAND_APP_NAME BRAND_BUNDLE_ID BRAND_SERVER_HOST MARKETING_VERSION; do
  [[ -n "$(setting "$key")" ]] || die "Brands/$brand/brand.xcconfig must set $key"
done
bundle_id="$(setting BRAND_BUNDLE_ID)"
[[ "$bundle_id" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]] \
  || die "BRAND_BUNDLE_ID '$bundle_id' is not a reverse-DNS identifier like com.example.app"
server_host="$(setting BRAND_SERVER_HOST)"
# The same rules as the app's ServerEndpoint (Sources/RellmCore/ServerEndpoint.swift), which would otherwise turn a host
# it rejects into rellm.org at launch: letters, digits, '-' and '.', not starting or ending with '.', no '..', and an
# optional port from 1 to 65535. Keep the two in step.
valid_server_host() {
  local host="$1" name port
  name="${host%%:*}"
  [[ "$name" =~ ^[A-Za-z0-9.-]+$ && "$name" != .* && "$name" != *. && "$name" != *..* ]] || return 1
  [[ "$host" == *:* ]] || return 0
  port="${host#*:}"
  [[ "$port" =~ ^[0-9]{1,5}$ ]] && (( 10#$port >= 1 && 10#$port <= 65535 ))
}
valid_server_host "$server_host" \
  || die "BRAND_SERVER_HOST '$server_host' must be a bare host like rellm.org or host:port (no https://, no path, no trailing dot, a port from 1 to 65535)"
[[ "$(setting MARKETING_VERSION)" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] \
  || die "MARKETING_VERSION '$(setting MARKETING_VERSION)' must look like 1.2.3"

# --- images -------------------------------------------------------------------------------------------------------
png_info() { file -bL "$1"; }
icon_info="$(png_info "$brand_dir/AppIcon.png")"
[[ "$icon_info" == PNG* && "$icon_info" == *"1024 x 1024"* ]] \
  || die "Brands/$brand/AppIcon.png must be a 1024x1024 PNG (it is: $icon_info)"
[[ "$icon_info" != *RGBA* && "$icon_info" != *"gray+alpha"* && "$icon_info" != *"colormap"* ]] \
  || die "Brands/$brand/AppIcon.png has transparency (or a palette); the App Store requires an opaque RGB icon with square corners -- iOS rounds them itself"
logo_info="$(png_info "$logo")"
[[ "$logo_info" == PNG* ]] || die "${logo#"$root/"} (the logo) must be a PNG (it is: $logo_info)"
[[ "$logo_info" =~ ([0-9]+)\ x\ ([0-9]+) && "${BASH_REMATCH[1]}" == "${BASH_REMATCH[2]}" && "${BASH_REMATCH[1]}" -ge 512 ]] \
  || die "${logo#"$root/"} (the logo) must be square and at least 512x512 (it is: $logo_info)"

resize() { # resize <size-in-px> <in> <out>
  if command -v sips >/dev/null 2>&1; then
    sips -z "$1" "$1" "$2" --out "$3" >/dev/null
  elif command -v convert >/dev/null 2>&1; then
    convert "$2" -resize "${1}x${1}" "$3"
  else
    die "need 'sips' (macOS) or ImageMagick's 'convert' to resize the logo"
  fi
}

gen="$root/Generated"
rm -rf "$gen"
assets="$gen/Brand.xcassets"
mkdir -p "$assets/AppIcon.appiconset" "$assets/BrandLogo.imageset" "$assets/LaunchBackground.colorset"

{
  cat "$brand_dir/brand.xcconfig"
  printf '\nBRAND_ID = %s\n' "$brand"
} > "$gen/Brand.xcconfig"

cat > "$assets/Contents.json" <<'JSON'
{ "info" : { "author" : "xcode", "version" : 1 } }
JSON

cp "$brand_dir/AppIcon.png" "$assets/AppIcon.appiconset/AppIcon.png"
cat > "$assets/AppIcon.appiconset/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "AppIcon.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON

# The logo is drawn 128pt wide in the app and on the launch screen: 1x/2x/3x = 128/256/384 px.
resize 128 "$logo" "$assets/BrandLogo.imageset/Logo@1x.png"
resize 256 "$logo" "$assets/BrandLogo.imageset/Logo@2x.png"
resize 384 "$logo" "$assets/BrandLogo.imageset/Logo@3x.png"
cat > "$assets/BrandLogo.imageset/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "Logo@1x.png", "idiom" : "universal", "scale" : "1x" },
    { "filename" : "Logo@2x.png", "idiom" : "universal", "scale" : "2x" },
    { "filename" : "Logo@3x.png", "idiom" : "universal", "scale" : "3x" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON

# The static launch screen's background: neutral (white / the web app's dark background), since it is shown before
# the app can know anything about the server's colors.
cat > "$assets/LaunchBackground.colorset/Contents.json" <<'JSON'
{
  "colors" : [
    {
      "idiom" : "universal",
      "color" : { "color-space" : "srgb", "components" : { "red" : "1.000", "green" : "1.000", "blue" : "1.000", "alpha" : "1.000" } }
    },
    {
      "idiom" : "universal",
      "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ],
      "color" : { "color-space" : "srgb", "components" : { "red" : "0.086", "green" : "0.094", "blue" : "0.114", "alpha" : "1.000" } }
    }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON

echo "Brand '$brand': $(setting BRAND_APP_NAME) ($bundle_id) -> https://$server_host"

if $assets_only; then
  echo "Wrote Generated/ (skipping XcodeGen)."
  exit 0
fi

command -v xcodegen >/dev/null 2>&1 || die "xcodegen is not installed (brew install xcodegen)"
(cd "$root" && xcodegen generate --spec project.yml --project .)
