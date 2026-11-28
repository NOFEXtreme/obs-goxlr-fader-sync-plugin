#!/bin/bash
set -euo pipefail

tag=${GITHUB_REF_NAME:?}
api="repos/${GITHUB_REPOSITORY:?}"
commit=$(git rev-parse HEAD)

fail() {
    echo "$*" >&2
    exit 1
}

check_tag() {
    refs=$(git ls-remote --tags origin "refs/tags/$tag" "refs/tags/$tag^{}")
    tagged=$(awk 'NR == 1 || $2 ~ /\^\{\}$/ { sha = $1 } END { print sha }' <<< "$refs")
    if [[ "$tagged" != "$commit" ]]; then
        fail "Tag $tag points to ${tagged:-no commit}, expected $commit."
    fi
}

number='(0|[1-9][0-9]*)'
if [[ "${GITHUB_REF_TYPE:-}" != tag || ! "$tag" =~ ^v$number\.$number\.$number(-beta\.$number)?$ ]]; then
    fail "Expected a stable or beta version tag, got $tag."
fi
prerelease=false
if [[ "$tag" == *-beta.* ]]; then prerelease=true; fi
check_tag

build="${GITHUB_RUN_ID:?}/${WINDOWS_ARTIFACT_ID:?}/${LINUX_ARTIFACT_ID:?}"
[[ $build =~ ^[0-9]+/[0-9]+/[0-9]+$ ]] || fail "Missing build artifact IDs."
provenance="<!-- fadersync-build: $build -->"
cd artifacts
sha256sum --strict --check SHA256SUMS.txt
expected=$(cat SHA256SUMS.txt; sha256sum SHA256SUMS.txt)
expected=$(jq -Rn '[inputs | capture("^(?<hash>[0-9a-f]{64})  (?<name>[^ ]+)$")
    | { key: .name, value: ("sha256:" + .hash) }] | from_entries' <<< "$expected")

read_release() {
    local delay
    # The release list can expose an ID before that ID is readable by the API.
    for delay in 1 2 4 0; do
        if release=$(gh api "$api/releases/$id" 2>&1); then
            return
        fi
        printf '%s\n' "$release" >&2
        if [[ "$release" != *'(HTTP 404)'* ]] || (( delay == 0 )); then return 1; fi
        sleep "$delay"
    done
}

matches_release() {
    jq -e --arg tag "$tag" --arg commit "$commit" --argjson pre "$prerelease" --argjson draft "$1" \
        --arg provenance "$provenance" --argjson id "$id" '
        .id == $id and .tag_name == $tag and .target_commitish == $commit and .prerelease == $pre and .draft == $draft
        and ((.body // "") | split("\n") | index($provenance) != null)' <<< "$release" > /dev/null
}

verify_assets() {
    jq -e --argjson expected "$expected" --arg mode "$1" '
        (.assets | type == "array" and (length == (map(.name) | unique | length)))
        and ($mode == "draft" or (.assets | length) == ($expected | length))
        and all(.assets[];
            $expected[.name] as $digest | $digest != null and
            (if .state == "uploaded" then .size > 0 and .digest == $digest
             else $mode == "draft" and .state == "starter" and .size == 0
                 and (.id | type == "number" and . > 0)
             end))' <<< "$release" > /dev/null || fail "Release $tag contains missing, unexpected or unverified assets ($1)."
}

id=$(gh api --paginate "$api/releases?per_page=100" --jq ".[] | select(.tag_name == \"$tag\") | .id")
if [[ -n "$id" ]]; then
    [[ "$id" =~ ^[0-9]+$ ]] || fail "Multiple releases found for $tag."
    read_release
    if matches_release false; then
        verify_assets complete
        printf 'Verified all published assets for `%s` at `%s`.\n' "$tag" "$commit" >> "$GITHUB_STEP_SUMMARY"
        exit 0
    fi
else
    notes="Built by [GitHub Actions](https://github.com/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID) from \`$commit\`."$'\n\n'"$provenance"
    release=$(gh api --method POST "$api/releases" \
        -f tag_name="$tag" -f target_commitish="$commit" -f name="Release $tag" \
        -f body="$notes" -F draft=true -F prerelease="$prerelease" -F generate_release_notes=true -f make_latest=false)
    id=$(jq -er '.id | numbers' <<< "$release")
fi

matches_release true || fail "Release $tag does not match commit $commit and the original build artifacts."
verify_assets draft

# A failed upload can leave an empty starter on the draft. Valid assets are kept.
while IFS= read -r asset_id; do
    gh api --method DELETE "$api/releases/assets/$asset_id"
done < <(jq -r '.assets[] | select(.state == "starter") | .id' <<< "$release")
while IFS= read -r name; do
    if jq -e --arg name "$name" 'any(.assets[]; .name == $name and .state == "uploaded")' <<< "$release" > /dev/null; then continue; fi
    gh api --method POST "https://uploads.github.com/$api/releases/$id/assets?name=$name" \
        -H 'Content-Type: application/octet-stream' --input "$name" --silent
done < <(jq -r 'keys[]' <<< "$expected")

read_release
matches_release true || fail "Draft $tag changed during upload."
verify_assets complete

check_tag
latest=true
if [[ "$prerelease" == true ]]; then latest=false; fi
release=$(gh api --method PATCH "$api/releases/$id" -F draft=false -f make_latest="$latest")
matches_release false || fail "Unexpected response after publishing $tag."
verify_assets complete
printf 'Published `%s` at `%s` with the verified build artifacts and SHA-256 manifest.\n' "$tag" "$commit" >> "$GITHUB_STEP_SUMMARY"
