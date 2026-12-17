#!/usr/bin/env bash
#   ./scripts/lint-bans.sh     exit 1 when a banned API or pattern appears
#   LINT_COMMITS=a..b          the commits whose messages are checked (default: what origin/main lacks)
# Each ban has no baseline: a new one starts with every violation cleaned up.

set -uo pipefail
cd "$(dirname "$0")/.."

fail=0

# name :: where :: files allowed (ERE on the path, or -) :: pattern (ERE) :: why, and what to use instead
BANS=(
'sf-symbol :: Sources :: - :: NSImage\(systemSymbolName|Image\(systemName|systemImage: :: Icons are Boltty'"'"'s own: BolttyIcon / BolttyIconView, drawn by scripts/render-icons.py.'
'system-accent :: Sources :: - :: controlAccentColor|Color\.accentColor|NSAccentColorName :: The accent is Boltty'"'"'s: BolttyBrand. The system accent counts only under Multicolor.'
'date-format-style :: Sources :: - :: Date\.FormatStyle|\.dateTime\b|\.formatted\(date: :: Date.FormatStyle returns empty strings under a regional override (en_US@rg=uazzzz): DateFormatter from a template.'
'iso8601-formatter :: Sources :: ^Sources/Boltty/Chat/Agent/ISO8601Stamp\.swift$ :: ISO8601DateFormatter :: Timestamps go through ISO8601Stamp: a formatter per stamp is ~3000x slower.'
'glass-container :: Sources :: - :: NSGlassEffectContainerView :: It draws the glass above the host and ignores its clip: the shell is PaletteGlassHost alone.'
'present-with-transaction :: Sources :: - :: presentsWithTransaction :: It starved the run loop: Metal views present on their own.'
'nsalert :: Sources :: ^Sources/Boltty/(UI/AgentPaletteController|UI/Settings/SettingsPages|Services/AppUpdater)\.swift$ :: NSAlert\( :: An alert activates Boltty and the panel hides under it: errors are a PaletteNoticeView. NSAlert only confirms what cannot be undone, in the files allowed.'
'swift-package :: Boltty.xcodeproj project.yml :: - :: XC(Remote|Local)SwiftPackageReference|^packages: :: No Swift packages: a dependency is asked about first.'
'ui-test-typing :: Tests/BolttyUITests :: - :: \.typeText\( :: UI tests paste text and name key positions (UITestKeyboard.key): typeText types by character, which a layout changes.'
'test-suite-defaults :: Tests :: ^Tests/BolttyTests/TestDefaults\.swift$ :: UserDefaults\(suiteName: :: Tests use isolatedDefaults(...): a bare suite leaves files in ~/Library/Preferences.'
'test-writes-real-defaults :: Tests :: - :: UserDefaults\.standard\.(set|setValue|removeObject|removePersistentDomain|setPersistentDomain) :: A test that writes the real defaults changes the person'"'"'s Boltty: isolatedDefaults(...).'
)

field() { awk -v n="$2" 'BEGIN { FS = " :: " } { print $(n + 1) }' <<< "$1"; }

stripped=$(mktemp -d)
trap 'rm -rf "$stripped"' EXIT
strip_comments() {
  local f
  for f in "$@"; do
    [[ -f "$stripped/$f" ]] && continue
    mkdir -p "$stripped/$(dirname "$f")"
    awk '
      { sub(/(^|[[:space:]])\/\/.*/, "") }
      /^[[:space:]]*\*/  { print ""; next }
      /^[[:space:]]*\/\*/ { print ""; next }
      { print }
    ' "$f" > "$stripped/$f"
  done
}

for entry in "${BANS[@]}"; do
  name=$(field "$entry" 0); where=$(field "$entry" 1); allowed=$(field "$entry" 2)
  regex=$(field "$entry" 3); why=$(field "$entry" 4)
  printf '' | grep -E "$regex" >/dev/null 2>&1
  if (( $? > 1 )); then echo "✗ [$name] the pattern does not compile: $regex"; fail=1; continue; fi
  files=()
  for place in $where; do
    if [[ ! -e "$place" ]]; then echo "✗ [$name] $place is gone: the ban checks nothing; move it with the code"; fail=1; continue 2; fi
    while IFS= read -r f; do files+=("$f"); done < <(
      if [[ -d "$place" ]]; then find "$place" -type f \( -name '*.swift' -o -name '*.pbxproj' \) | sort; else echo "$place"; fi)
  done
  if [[ "$allowed" != "-" ]]; then
    homes=$(printf '%s\n' "${files[@]}" | grep -E "$allowed" || true)
    if [[ -z "$homes" ]]; then echo "✗ [$name] no file matches its allowed list ($allowed): update the ban with the move"; fail=1; fi
  fi
  strip_comments "${files[@]}"
  hits=$(cd "$stripped" && grep -nE -- "$regex" "${files[@]}" /dev/null || true)
  if [[ "$allowed" != "-" ]]; then
    hits=$(printf '%s\n' "$hits" | while IFS= read -r line; do
      [[ -z "$line" || "${line%%:*}" =~ $allowed ]] || printf '%s\n' "$line"
    done)
  fi
  if [[ -n "$hits" ]]; then
    echo "✗ [$name] $why"
    printf '%s\n' "$hits" | cut -c1-200 | sed 's/^/    /'
    fail=1
  fi
done

strip_comments $(find Sources/Boltty Tests -name '*.swift' -type f | sort)
hooks=$(cd "$stripped" && find Sources/Boltty -name '*.swift' -type f | sort | xargs awk '
  {
    line = $0; declared = ""
    if (match(line, /(var|let|func)[[:space:]]+[A-Za-z_]+ForTesting/)) {
      declared = substr(line, RSTART, RLENGTH); sub(/^(var|let|func)[[:space:]]+/, "", declared)
      print "decl " declared " " FILENAME ":" FNR
    }
    rest = line
    while (match(rest, /[A-Za-z_]+ForTesting/)) {
      name = substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
      if (name == declared) continue
      if (declared != "") print "edge " declared " " name
      else print "use " name " " FILENAME ":" FNR ":" line
    }
  }')
tested=$(cd "$stripped" && grep -rhoE '[A-Za-z_]+ForTesting' Tests | sort -u)
alive=$(awk '
  FNR == NR { if ($0 != "") alive[$0] = 1; next }
  $1 == "edge" { from[++e] = $2; to[e] = $3 }
  $1 == "use" { alive[$2] = 1 }
  END {
    do { grew = 0; for (i = 1; i <= e; i++) if ((from[i] in alive) && !(to[i] in alive)) { alive[to[i]] = 1; grew = 1 } } while (grew)
    for (a in alive) print a
  }' <(printf '%s\n' "$tested") <(printf '%s\n' "$hooks") | sort -u)
dead=$(awk '$1 == "decl" { print $2 " " $3 }' <<< "$hooks" | while read -r name where; do
  grep -qxF -- "$name" <<< "$alive" || echo "$where  $name"
done)
if [[ -n "$dead" ]]; then
  echo "✗ [unused-test-hook] A *ForTesting hook that no test reads, directly or through code that is read, is dead: delete it."
  printf '%s\n' "$dead" | sed 's/^/    /'
  fail=1
fi

range="${LINT_COMMITS:-}"
if [[ -z "$range" ]] && git rev-parse -q --verify origin/main >/dev/null; then range="origin/main..HEAD"; fi
[[ "$range" == 0000000* ]] && range=""
if [[ -n "$range" ]]; then
  if ! messages=$(git log --format='%h %s%n%b' "$range" 2>&1); then
    echo "✗ [agent-attribution] cannot read the commits $range: the check did not run ($messages)"
    exit 1
  fi
  credited=$(printf '%s\n' "$messages" | grep -iE '^(co-authored-by:|.*generated with \[?claude)' || true)
  if [[ -n "$credited" ]]; then
    echo "✗ [agent-attribution] A commit's author is the maintainer: no Co-Authored-By or agent credit ($range)."
    printf '%s\n' "$credited" | sed 's/^/    /'
    fail=1
  fi
fi

(( fail == 0 )) && echo "✓ Bans clean (${#BANS[@]} bans${range:+, commits $range})"
exit $fail
