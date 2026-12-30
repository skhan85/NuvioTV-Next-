#!/usr/bin/env bash
# KhanFliX NeXt: check that next-overlay/ and next-patches/source-*.patch still go onto the newest
# upstream code, the same way next-release.yml puts them on. Linux, about 30 seconds, no Mac.
# Used by Saad's VPS agent before it pushes an automatic fix, and handy by hand:
#   scripts/check_patches.sh            # upstream tip
#   scripts/check_patches.sh <sha>      # a given upstream commit
set -euo pipefail
fork="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(sed -n 's/^  SOURCE_REPO: *//p' "${fork}/.github/workflows/next-release.yml" | head -n1)"
branch="$(sed -n 's/^  SOURCE_BRANCH: *//p' "${fork}/.github/workflows/next-release.yml" | head -n1)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

git clone -q --depth 50 --branch "${branch}" "https://github.com/${repo}.git" "${work}/src"
cd "${work}/src"
if [[ -n "${1:-}" ]]; then git fetch -q --depth 50 origin "$1" && git checkout -q "$1"; fi
echo "upstream ${repo}@$(git rev-parse --short=7 HEAD)"

overlay="${fork}/next-overlay"
while IFS= read -r file; do
  rel="${file#"${overlay}"/}"
  if [[ -e "${rel}" ]]; then echo "FAIL: next-overlay would overwrite ${rel}"; exit 1; fi
  mkdir -p "$(dirname "${rel}")"
  cp "${file}" "${rel}"
done < <(find "${overlay}" -type f | sort)

for patch in "${fork}"/next-patches/source-*.patch; do
  if ! git apply "${patch}" 2>"${work}/err"; then
    echo "FAIL: $(basename "${patch}")"; cat "${work}/err"; exit 1
  fi
done

if grep -rIl --exclude-dir=.git -e '^<<<<<<< ' -e '^>>>>>>> ' . >/dev/null; then
  echo "FAIL: conflict markers in the patched tree"; exit 1
fi
echo "OK: overlay and $(ls "${fork}"/next-patches/source-*.patch | wc -l) patches apply"
