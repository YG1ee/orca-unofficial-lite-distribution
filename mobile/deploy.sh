#!/usr/bin/env bash
# Usage: ./deploy.sh [version] [extra gh release create args...]  e.g. ./deploy.sh 0.0.78 --draft
set -euo pipefail

mobile_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="${ORCA_RELEASE_REPO:-YG1ee/orca-unofficial-lite-distribution}"

if [[ $# -gt 0 && "$1" != -* ]]; then
  version="$1"
  shift
else
  version="$(node -p 'require(process.argv[1]).expo.version' "$mobile_dir/app.json")"
fi
tag="android-v$version"

notes_template="$mobile_dir/note.txt"
if [[ ! -s "$notes_template" ]]; then
  echo "Missing or empty release notes: $notes_template" >&2
  exit 1
fi

tag_pattern='^android-v[0-9]+[.][0-9]+[.][0-9]+$'
if [[ ! "$tag" =~ $tag_pattern ]]; then
  echo "Invalid Android version: $version" >&2
  exit 1
fi

prev_tag="${ORCA_PREV_TAG:-}"
if [[ -n "$prev_tag" ]]; then
  if [[ ! "$prev_tag" =~ $tag_pattern ]]; then
    echo "Invalid ORCA_PREV_TAG: $prev_tag" >&2
    exit 1
  fi
else
  prev_tag="$(
    gh api --paginate "repos/$repo/releases?per_page=100" \
      --jq '.[] | select(.draft == false) | .tag_name' |
      awk -v pattern="$tag_pattern" '$0 ~ pattern { sub(/^android-v/, ""); print }' |
      sort -t. -k1,1n -k2,2n -k3,3n |
      awk -F '[.]' -v current="$version" '
        BEGIN { split(current, v, "[.]") }
        $1 < v[1] || ($1 == v[1] && ($2 < v[2] || ($2 == v[2] && $3 < v[3]))) {
          best = "android-v" $0
        }
        END { print best }
      '
  )"
fi

notes_file="$(mktemp "${TMPDIR:-/tmp}/orca-release-notes.XXXXXXXX")"
trap 'rm -f "$notes_file"' EXIT
# Drop any Full Changelog line in the template; the link always goes last.
# $(...) also trims the blank lines left at the end.
notes="$(sed -E '/^(\*\*)?Full Changelog(\*\*)?:/d' "$notes_template")"
printf '%s\n' "$notes" > "$notes_file"
if [[ -n "$prev_tag" ]]; then
  printf '\n**Full Changelog**: https://github.com/%s/compare/%s...%s\n' "$repo" "$prev_tag" "$tag" >> "$notes_file"
fi
echo "Release notes:"
cat "$notes_file"

assets=()
for file in "orca-$version.apk" "orca-$version.apk.sha256"; do
  if [[ ! -f "$mobile_dir/$file" ]]; then
    echo "Missing: $mobile_dir/$file. Run make-apk.sh first." >&2
    exit 1
  fi
  assets+=("$mobile_dir/$file")
done

draft=false
for arg in "$@"; do
  case "$arg" in
    -d|--draft|--draft=true) draft=true ;;
    --draft=false) draft=false ;;
  esac
done

if is_draft="$(gh release view "$tag" -R "$repo" --json isDraft -q .isDraft 2>/dev/null)"; then
  echo "Release $tag exists; updating notes and uploading assets with --clobber"
  gh release edit "$tag" -R "$repo" --notes-file "$notes_file"
  gh release upload "$tag" "${assets[@]}" -R "$repo" --clobber
  if [[ "$is_draft" == true && "$draft" == false ]]; then
    gh release edit "$tag" -R "$repo" --draft=false
  fi
else
  gh release create "$tag" "${assets[@]}" \
    -R "$repo" \
    --title "$tag" \
    --notes-file "$notes_file" \
    "$@"
fi

gh release view "$tag" -R "$repo" --json url -q .url
