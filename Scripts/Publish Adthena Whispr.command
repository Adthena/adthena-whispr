#!/bin/bash
# Run from Finder on the maintainer's Mac to publish the current main commit.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
repo=Adthena/adthena-whispr
remote="https://github.com/$repo.git"
archive=AdthenaWhispr-macOS.zip
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
tag="v$version"
commit="$(git rev-parse HEAD)"

push_url="$(git remote get-url --push origin)"
# Accept a clone made over HTTPS or SSH.
if [[ ( "$push_url" != "$remote" && "$push_url" != "git@github.com:$repo.git" ) ||
      "$(git branch --show-current)" != main ]]; then
    echo "Publish from the main branch of $repo." >&2
    exit 1
fi
if [[ -n "$(git status --porcelain)" ]]; then
    echo "Commit or set aside local changes before publishing." >&2
    exit 1
fi
echo "Checking GitHub for $repo $tag..."
gh repo view "$repo" --json url --jq .url
if git -c credential.helper= -c 'credential.helper=!gh auth git-credential' ls-remote --exit-code "$remote" "refs/tags/$tag"; then
    echo "$tag already exists. No release was changed." >&2
    exit 1
elif [[ $? -ne 2 ]]; then
    echo "Could not check GitHub tags." >&2
    exit 1
fi

./test.sh
if [[ ! -f .build/package-revision || "$(head -1 .build/package-revision)" != "$commit" ]] ||
   ! tail -n +2 .build/package-revision | shasum -a 256 -c -; then
    ./build.sh --package
fi
(cd dist && shasum -a 256 -c "$archive.sha256")
[[ "$(git rev-parse HEAD)" == "$commit" && -z "$(git status --porcelain)" ]]

git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push origin "$commit:refs/heads/main"
gh release create "$tag" "dist/$archive" "dist/$archive.sha256" \
    --repo "$repo" --target "$commit" --latest --title "Adthena Whispr $version" --notes-file - <<NOTES
<img src="https://raw.githubusercontent.com/$repo/$commit/logo.png" width="128" alt="Adthena Whispr">

**Download AdthenaWhispr-macOS.zip** below for Apple silicon and Intel Macs running macOS 14 or later.

Unzip it, drag Adthena Whispr into Applications, and open it. This build is locally signed and isn't notarized by Apple. If macOS blocks it and you trust the download, follow [Apple's Open Anyway instructions](https://support.apple.com/en-us/102445).

Follow Setup to add your OpenAI API key and grant Microphone and Accessibility access. Dictation streams audio to OpenAI. API charges apply.
NOTES
check="$(mktemp -d "$PWD/.build/download.XXXXXXXX")"
trap 'rm -rf "$check"' EXIT
gh release download "$tag" --repo "$repo" --dir "$check" --pattern "$archive" --pattern "$archive.sha256"
cmp "dist/$archive" "$check/$archive"
cmp "dist/$archive.sha256" "$check/$archive.sha256"
echo "Published and verified https://github.com/$repo/releases/download/$tag/$archive"
