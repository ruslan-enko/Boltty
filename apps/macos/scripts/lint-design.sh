#!/usr/bin/env bash
#   ./scripts/lint-design.sh                    exit 1 on a violation the baseline does not hold
#   ./scripts/lint-design.sh --update-baseline  drop fixed lines from the baseline; it never adds one
# The baseline holds lines, not files: a new violation in a file it names still fails.

set -uo pipefail
cd "$(dirname "$0")/.."

BASELINE="scripts/lint-baseline.txt"
MODE="${1:-check}"
SEARCH="Sources/Boltty"
EXCLUDE='(^|/)(BolttyBrand|BolttyTypeface|MascotPalette)\.swift$'

if [[ ! -d "$SEARCH" ]]; then
  echo "✗ $SEARCH is gone: the design contract checks nothing. Point the linter at the sources."
  exit 2
fi

# name :: pattern (ERE) :: what to use instead
RULES=(
'layer-radius :: \.cornerRadius[[:space:]]*=[[:space:]]*[0-9.]*[1-9] :: A corner comes from PaletteCorner (renderedCorner, inset(by:)) or a named AgentPaletteMetrics value, never a literal.'
'nsvisualeffect :: NSVisualEffectView :: Glass is the system'"'"'s: PaletteGlassHost, GlassCircleButton, NSGlassEffectView.'
'cifilter-blur :: CIFilter\(name:[[:space:]]*"CIGaussianBlur" :: No Core Image blur: Accelerate'"'"'s tent filter or the system glass.'
'nscolor-components :: NSColor\((srgbRed|red|calibratedRed|deviceRed|hue|white): :: A colour with a hue is OKLCH(l, c, h); white, black and greys are NSColor.white / .black or PaletteInk.'
'nsfont-size :: NSFont\.systemFont\(ofSize: :: SF Pro through appFont(size:weight:), at a size from AgentPaletteMetrics.'
'swiftui-corner :: \.cornerRadius\([^:]*\) :: RoundedRectangle(cornerRadius:style: .continuous) or ConcentricRectangle().'
'swiftui-material :: \.(ultraThin|thin|regular|thick|ultraThick)Material :: Glass is the system'"'"'s: .glassEffect, with density over it.'
'swiftui-blur :: \.blur\(radius: :: A blur is not glass: .glassEffect.'
'swiftui-font-custom :: \.font\(\.custom\( :: SF Pro: a text style of BolttyInterfaceTypography.'
'swiftui-font-size :: \.font\(\.system\(size: :: A text style (.body, .callout…), so Dynamic Type applies; a fixed size is BolttyInterfaceTypography.fixed.'
'rounded-face :: (design:[[:space:]]*|withDesign\(|fontDesign\()\.rounded :: The app is set in SF Pro. SF Pro Rounded is only for the name as a logo (BRAND.md).'
'hex :: 0x[0-9A-Fa-f]{6} :: A colour is OKLCH(l, c, h); palette data lives in BolttyBrand and MascotPalette.'
)

field() { awk -v n="$2" 'BEGIN { FS = " :: " } { print $(n + 1) }' <<< "$1"; }

for entry in "${RULES[@]}"; do
  printf '' | grep -E "$(field "$entry" 1)" >/dev/null 2>&1
  if (( $? > 1 )); then
    echo "✗ [$(field "$entry" 0)] the pattern does not compile: a rule that cannot run passes everything."
    exit 2
  fi
done

files=$(find "$SEARCH" -name '*.swift' -type f | grep -Ev "$EXCLUDE" | sort)

collect() {
  local entry name regex
  for entry in "${RULES[@]}"; do
    name=$(field "$entry" 0); regex=$(field "$entry" 1)
    # shellcheck disable=SC2086
    grep -HE -- "$regex" $files /dev/null 2>/dev/null \
      | grep -vE '^[^:]+:[[:space:]]*(//|\*|/\*)' \
      | awk -v rule="$name" '{
          i = index($0, ":"); file = substr($0, 1, i - 1); line = substr($0, i + 1)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
          print file ":" rule ":" line }'
  done | sort | uniq -c | sed -E 's/^ *([0-9]+) (.*)$/\2  ×\1/'
}

hint_for() {
  local entry
  for entry in "${RULES[@]}"; do
    [[ "$(field "$entry" 0)" == "$1" ]] && { field "$entry" 2; return; }
  done
}

CURRENT=$(collect)
OLD=$( [[ -f "$BASELINE" ]] && grep -v '^$' "$BASELINE" | sort -u || true)
NEW=$(comm -13 <(printf '%s\n' "$OLD") <(printf '%s\n' "$CURRENT") | grep -v '^$' || true)
FIXED=$(comm -23 <(printf '%s\n' "$OLD") <(printf '%s\n' "$CURRENT") | grep -v '^$' | while IFS= read -r l; do
  grep -qF -- "${l%  ×*}  ×" <<< "$NEW" || printf '%s\n' "$l"
done)

if [[ "$MODE" == "--update-baseline" ]]; then
  comm -12 <(printf '%s\n' "$OLD") <(printf '%s\n' "$CURRENT") | grep -v '^$' > "$BASELINE"
  echo "$BASELINE holds $(grep -c . "$BASELINE") lines. It only shrinks: a new violation is fixed, not added."
  exit 0
fi

if [[ -n "$FIXED" ]]; then
  echo "✓ Fixed since the baseline was written (run --update-baseline to keep them fixed):"
  printf '%s\n' "$FIXED" | sed 's/^/    /'
fi

if [[ -z "$NEW" ]]; then
  echo "✓ Design contract clean ($(printf '%s\n' "$OLD" | grep -c .) baselined lines left)"
  exit 0
fi

echo "✗ Design contract (AGENTS.md, Design contract):"
printf '%s\n' "$NEW" | while IFS= read -r hit; do
  file=${hit%%:*}; rest=${hit#*:}; rule=${rest%%:*}; line=${rest#*:}; line=${line%  ×1}
  echo "  $file"
  echo "    $line"
  echo "    [$rule] $(hint_for "$rule")"
done
exit 1
