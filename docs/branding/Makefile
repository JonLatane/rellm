# Renders every brand's artwork from its SVG source. `make -C docs/branding` (or `make branding` in docs/)
# re-renders whatever is out of date; `make -B -C docs/branding` re-renders everything. See README.md.
#
# Needs rsvg-convert (librsvg: `brew install librsvg`, `apt-get install librsvg2-bin`) and ImageMagick
# (`magick` from 7, or `convert` from 6).

BRANDS := rellm bullcity oakcity jonline

MAGICK ?= $(if $(shell command -v magick),magick,convert)
# No timestamps in the PNGs, so re-rendering an unchanged SVG changes no committed file. (ImageMagick 6 writes a
# `date:timestamp` text chunk even after -strip, hence excluding the text chunk types themselves.)
PNG_OPTS := -strip -define png:exclude-chunk=date,time,tEXt,zTXt,iTXt
# iOS's app-icon corner radius, as a fraction of the icon's size (0.2237 x 1024).
ROUNDED_RADIUS := 229
# The same proportion on the macOS icon's 824 px body.
MACOS_RADIUS := 184
FAVICON_SIZES := 16 32 48 64 128 256

.PHONY: all clean
all: $(foreach b,$(BRANDS),$(b)/icon.png $(b)/icon-rounded.png $(b)/icon-macos.png $(b)/favicon.ico) rellm/emblem.png

# The master: square, full bleed, 1024 px and opaque (the App Store rejects an icon with an alpha channel).
%/icon.png: %/icon.svg
	rsvg-convert -w 1024 -h 1024 $< | $(MAGICK) - -background black -alpha remove -alpha off $(PNG_OPTS) PNG24:$@

# The same art with iOS-style rounded corners, transparent outside them: for places that show it as-is.
%/icon-rounded.png: %/icon.png
	$(MAGICK) $< -alpha set \
		\( -size 1024x1024 xc:none -fill white -draw "roundrectangle 0,0,1023,1023,$(ROUNDED_RADIUS),$(ROUNDED_RADIUS)" \) \
		-compose DstIn -composite $(PNG_OPTS) PNG32:$@

# The macOS flavor: macOS draws app icons as they are, with no rounding of its own and a margin around the shape, so
# the artwork is scaled to Apple's 824 px body on the 1024 px canvas (macOS icon grid) with rounded corners.
%/icon-macos.png: %/icon.png
	$(MAGICK) $< -resize 824x824 -alpha set \
		\( -size 824x824 xc:none -fill white -draw "roundrectangle 0,0,823,823,$(MACOS_RADIUS),$(MACOS_RADIUS)" \) \
		-compose DstIn -composite -compose Over -background none -gravity center -extent 1024x1024 $(PNG_OPTS) PNG32:$@

# Rellm's bare emblem (no backdrop, transparent): for READMEs, over light/dark themes, etc.
rellm/emblem.png: rellm/emblem.svg
	rsvg-convert -w 1024 -h 1024 $< | $(MAGICK) - $(PNG_OPTS) PNG32:$@

# A real multi-resolution ICO (a renamed PNG isn't one, and many browsers/OSes refuse it): each size rendered from
# the SVG, not scaled down from a PNG. Built from the brand's icon, except Rellm's, which uses its emblem.
FAVICON_SOURCE_rellm := rellm/emblem.svg
favicon_source = $(or $(FAVICON_SOURCE_$(1)),$(1)/icon.svg)
.SECONDEXPANSION:
%/favicon.ico: $$(call favicon_source,$$*)
	tmpdir=$$(mktemp -d); \
	for size in $(FAVICON_SIZES); do rsvg-convert -w $$size -h $$size $< -o $$tmpdir/$$size.png; done; \
	$(MAGICK) $(foreach s,$(FAVICON_SIZES),$$tmpdir/$(s).png) $@; \
	status=$$?; rm -rf $$tmpdir; exit $$status

# Jonline's icon is a photograph embedded in its SVG (`<image href="photo.jpg">`, which `make` can't see): replacing
# the photo must re-render the master (and the PNGs derived from it) and the favicon.
jonline/icon.png jonline/favicon.ico: jonline/photo.jpg

clean:
	rm -f $(foreach b,$(BRANDS),$(b)/icon.png $(b)/icon-rounded.png $(b)/icon-macos.png $(b)/favicon.ico) rellm/emblem.png
