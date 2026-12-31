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
#   Logo.png         optional: square PNG, at least 512x512, transparent background is fine -- the stand-in for the
#                    server's own logo until it has been downloaded (and the launch image's, below). Default: AppIcon.png.
#   LaunchImage.png  optional: square PNG, at least 512x512 -- the image on the static launch screen, shown before the app
#                    can run (it is the app's name-less first impression, so it should look like the icon). Default:
#                    Logo.png, else AppIcon.png.
#   AppIconMac.png   optional: 1024x1024 PNG with transparency -- the icon for the Mac version, drawn as macOS draws icons
#                    (rounded, with a margin: docs/branding's icon-macos.png). Default: AppIcon.png, scaled.
# Any of these may be a symlink: the brands in this repo link to their artwork in docs/branding, its one source.
#
# Writes (all git-ignored):
#   Generated/Brand.xcconfig   the brand's settings
#   Generated/Rellm.iOS.entitlements, Rellm.macOS.entitlements
#                              Resources/'s entitlements with the `webcredentials:` placeholder replaced by one entry per
#                              host in docs/branding/brands.txt (the brand's own first), see below
#   Generated/Brand.xcassets   AppIcon (iOS and Mac), BrandLogo, LaunchLogo and LaunchBackground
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
# An optional image of the brand: its own file if present, else `fallback`. (A symlink to nothing is an error, not absent.)
optional_image() { # optional_image <name> <fallback-path>
  local path="$brand_dir/$1"
  if [[ -e "$path" ]]; then echo "$path"
  elif [[ -L "$path" ]]; then die "Brands/$brand/$1 is a symlink to a file that isn't there"
  else echo "$2"
  fi
}
logo="$(optional_image Logo.png "$brand_dir/AppIcon.png")"
launch_image="$(optional_image LaunchImage.png "$logo")"
mac_icon="$(optional_image AppIconMac.png "$brand_dir/AppIcon.png")"

# --- brand.xcconfig -----------------------------------------------------------------------------------------------
setting() { # setting <KEY> [xcconfig]: value of an active (non-commented) `KEY = value` line (default: this brand's)
  sed -n -E "s|^[[:space:]]*$1[[:space:]]*=[[:space:]]*([^/[:space:]][^[:space:]]*(.*[^[:space:]])?)[[:space:]]*(//.*)?$|\1|p" \
    "${2:-$brand_dir/brand.xcconfig}" | tail -n 1
}
for key in BRAND_APP_NAME BRAND_BUNDLE_ID BRAND_SERVER_HOST MARKETING_VERSION; do
  [[ -n "$(setting "$key")" ]] || die "Brands/$brand/brand.xcconfig must set $key"
done
# The app name is also the bundle's file name (PRODUCT_NAME), and on a Mac every brand's app is installed into the same
# /Applications: two brands with one name would replace each other there. (Its file system ignores case.)
app_name="$(setting BRAND_APP_NAME)"
[[ "$app_name" != *[/:]* ]] || die "BRAND_APP_NAME '$app_name' can't contain / or : (it is the app's file name)"
for other in "$root"/Brands/*/brand.xcconfig; do
  [[ "$other" != "$brand_dir/brand.xcconfig" ]] || continue
  other_name="$(setting BRAND_APP_NAME "$other")"
  [[ "$(tr '[:upper:]' '[:lower:]' <<<"$other_name")" != "$(tr '[:upper:]' '[:lower:]' <<<"$app_name")" ]] \
    || die "BRAND_APP_NAME '$app_name' is also the name of ${other#"$root/"}; each brand's must be different"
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
check_square_png() { # check_square_png <path> <what> <minimum-size-in-px>
  local info
  info="$(png_info "$1")"
  [[ "$info" == PNG* ]] || die "${1#"$root/"} ($2) must be a PNG (it is: $info)"
  [[ "$info" =~ ([0-9]+)\ x\ ([0-9]+) && "${BASH_REMATCH[1]}" == "${BASH_REMATCH[2]}" && "${BASH_REMATCH[1]}" -ge "$3" ]] \
    || die "${1#"$root/"} ($2) must be square and at least ${3}x${3} (it is: $info)"
}
check_square_png "$logo" "the logo" 512
check_square_png "$launch_image" "the launch image" 512
check_square_png "$mac_icon" "the Mac icon" 1024

resize() { # resize <size-in-px> <in> <out>
  if command -v sips >/dev/null 2>&1; then
    sips -z "$1" "$1" "$2" --out "$3" >/dev/null
  elif command -v convert >/dev/null 2>&1; then
    convert "$2" -resize "${1}x${1}" "$3"
  else
    die "need 'sips' (macOS) or ImageMagick's 'convert' to resize images"
  fi
}

gen="$root/Generated"
rm -rf "$gen"
assets="$gen/Brand.xcassets"
mkdir -p "$assets/AppIcon.appiconset" "$assets/BrandLogo.imageset" "$assets/LaunchLogo.imageset" \
  "$assets/LaunchBackground.colorset"

{
  cat "$brand_dir/brand.xcconfig"
  printf '\nBRAND_ID = %s\n' "$brand"
  # The Associated Domains entitlement takes a bare host: Apple's applinks: entries have no port (a link on another port isn't
  # associated with the app, whatever the entry says), so a host:port brand gets its host alone.
  printf 'BRAND_ASSOCIATED_DOMAIN = %s\n' "${server_host%%:*}"
} > "$gen/Brand.xcconfig"

# --- entitlements ---------------------------------------------------------------------------------------------------
# Saved passwords (`webcredentials:`): the app asks for EVERY brand's host in docs/branding/brands.txt, its own first, so the
# system's AutoFill and password managers offer a login saved for any of our servers in any brand's app. (Each of those servers
# must name every brand's app in its apple-app-site-association: the same APPLE_APP_IDS everywhere. The entitlement is fixed at
# build time, so a server typed into the sign-in form that isn't listed there can't be matched.) The links the app opens
# (`applinks:`) stay with its own host.
brands_file="$root/../../docs/branding/brands.txt"
login_domains="${server_host%%:*}"
if [[ -f "$brands_file" ]]; then
  while read -r listed_brand listed_host extra; do
    [[ -z "$listed_brand" || "$listed_brand" == \#* ]] && continue
    [[ -n "$listed_host" && -z "$extra" && "$listed_host" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && "$listed_host" == *.* && "$listed_host" != *..* ]] \
      || die "docs/branding/brands.txt: '$listed_brand ${listed_host:-}${extra:+ $extra}' must be '<brand> <bare host>'"
    [[ " $login_domains " == *" $listed_host "* ]] || login_domains+=" $listed_host"
  done < "$brands_file"
else
  echo "warning: docs/branding/brands.txt is missing; saved passwords are limited to the brand's own host" >&2
fi
# The same hosts, for the app itself: the sign-in form is offered to the password manager only while the typed server is one of them.
printf 'BRAND_LOGIN_DOMAINS = %s\n' "$login_domains" >> "$gen/Brand.xcconfig"
expand_entitlements() { # expand_entitlements <template> <output>
  grep -q '@LOGIN_DOMAINS@' "$1" || die "${1#"$root/"} has no webcredentials:@LOGIN_DOMAINS@ placeholder"
  awk -v domains="$login_domains" '
    index($0, "webcredentials:@LOGIN_DOMAINS@") {
      indent = $0; sub(/<.*/, "", indent)
      n = split(domains, hosts, " ")
      for (i = 1; i <= n; i++) print indent "<string>webcredentials:" hosts[i] "</string>"
      next
    }
    { print }' "$1" > "$2"
}
expand_entitlements "$root/Resources/Rellm.iOS.entitlements" "$gen/Rellm.iOS.entitlements"
expand_entitlements "$root/Resources/Rellm.macOS.entitlements" "$gen/Rellm.macOS.entitlements"

cat > "$assets/Contents.json" <<'JSON'
{ "info" : { "author" : "xcode", "version" : 1 } }
JSON

# One 1024 px icon for iOS, and the sizes macOS wants for the Mac version (16-512 pt at 1x and 2x).
cp "$brand_dir/AppIcon.png" "$assets/AppIcon.appiconset/AppIcon.png"
mac_entries=""
for points in 16 32 128 256 512; do
  for scale in 1 2; do
    pixels=$((points * scale))
    file="Mac-${points}@${scale}x.png"
    resize "$pixels" "$mac_icon" "$assets/AppIcon.appiconset/$file"
    mac_entries+=$',\n'"    { \"filename\" : \"$file\", \"idiom\" : \"mac\", \"scale\" : \"${scale}x\", \"size\" : \"${points}x${points}\" }"
  done
done
cat > "$assets/AppIcon.appiconset/Contents.json" <<JSON
{
  "images" : [
    { "filename" : "AppIcon.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }$mac_entries
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON

# The logo (in the app, until the server's own is downloaded) and the launch image (on iOS's static launch screen) are
# drawn 128pt wide -- the same size as the splash screen's logo, so nothing jumps when it takes over: 1x/2x/3x =
# 128/256/384 px.
write_imageset() { # write_imageset <imageset-name> <source-image>
  local dir="$assets/$1.imageset"
  resize 128 "$2" "$dir/Image@1x.png"
  resize 256 "$2" "$dir/Image@2x.png"
  resize 384 "$2" "$dir/Image@3x.png"
  cat > "$dir/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "Image@1x.png", "idiom" : "universal", "scale" : "1x" },
    { "filename" : "Image@2x.png", "idiom" : "universal", "scale" : "2x" },
    { "filename" : "Image@3x.png", "idiom" : "universal", "scale" : "3x" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
}
write_imageset BrandLogo "$logo"
write_imageset LaunchLogo "$launch_image"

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
