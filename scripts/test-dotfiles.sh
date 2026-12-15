#!/usr/bin/env bash
# Offline/CI verification suite for dotfiles scripts, templates, and backup tools.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BIN_DIR="${REPO_ROOT}/home/dot_local/bin"

echo "=== 1. POSIX sh & Bash syntax checks ==="
for f in "${BIN_DIR}/executable_bcp" "${BIN_DIR}/executable_bmv" "${BIN_DIR}/executable_brv"; do
  sh -n "${f}"
  echo "  [OK] sh -n $(basename "${f}")"
done
for f in "${REPO_ROOT}/scripts/update-plugins.sh" "${REPO_ROOT}/scripts/build-offline-bundle.sh" "${REPO_ROOT}/scripts/test-dotfiles.sh"; do
  bash -n "${f}"
  echo "  [OK] bash -n $(basename "${f}")"
done

if command -v shellcheck >/dev/null 2>&1; then
  echo "=== 2. shellcheck ==="
  shellcheck -s sh "${BIN_DIR}/executable_bcp" "${BIN_DIR}/executable_bmv" "${BIN_DIR}/executable_brv"
  shellcheck -x -s bash "${REPO_ROOT}/scripts/update-plugins.sh" "${REPO_ROOT}/scripts/build-offline-bundle.sh" "${REPO_ROOT}/scripts/test-dotfiles.sh"
  echo "  [OK] shellcheck passed"
else
  echo "=== 2. shellcheck (not installed locally; skipped) ==="
fi

echo "=== 3. Functional tests for bcp, bmv, brv ==="
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT
mkdir -p "${TMP_DIR}/work" "${TMP_DIR}/alt" "${TMP_DIR}/tmpbox"

BCP="${BIN_DIR}/executable_bcp"
BMV="${BIN_DIR}/executable_bmv"
BRV="${BIN_DIR}/executable_brv"

(
  cd "${TMP_DIR}/work"
  printf 'v1\n' > app.conf

  # bcp in-place
  bak1="$("${BCP}" app.conf)"
  test -f "${bak1}"
  test -f app.conf
  grep -qx 'v1' "${bak1}"

  # bcp -t <dir>
  bak2="$("${BCP}" -t "${TMP_DIR}/alt" app.conf)"
  case "${bak2}" in "${TMP_DIR}/alt/app.conf."*.bak) ;; *) echo "Unexpected bak2=${bak2}" >&2; exit 1 ;; esac
  test -f "${bak2}"

  # bcp -t (without dir -> $TEMP)
  bak3="$(TEMP="${TMP_DIR}/tmpbox" "${BCP}" -t app.conf)"
  case "${bak3}" in "${TMP_DIR}/tmpbox/app.conf."*.bak) ;; *) echo "Unexpected bak3=${bak3}" >&2; exit 1 ;; esac
  test -f "${bak3}"

  # brv must refuse to overwrite without -f
  if "${BRV}" "${bak2}" >/dev/null 2>&1; then
    echo "Expected brv to refuse overwrite without -f" >&2
    exit 1
  fi
  test -f "${bak2}"

  # Modify app.conf, then brv -f restores into current workdir via mv
  printf 'v2\n' > app.conf
  restored="$("${BRV}" -f "${bak2}")"
  test "${restored}" = "./app.conf"
  test ! -e "${bak2}"
  grep -qx 'v1' app.conf

  # bmv directory with trailing slash -> brv without conflict
  mkdir -p mydir
  printf 'inside\n' > mydir/data.txt
  dbak="$("${BMV}" -t "${TMP_DIR}/alt" mydir/)"
  test ! -e mydir
  test -f "${dbak}/data.txt"
  "${BRV}" "${dbak}" >/dev/null
  test ! -e "${dbak}"
  grep -qx 'inside' mydir/data.txt
)
echo "  [OK] bcp / bmv / brv functional tests passed"

echo "=== 4. Structural checks ==="
test "$(cat "${REPO_ROOT}/.chezmoiroot")" = "home"
for req in \
  home/dot_zshrc.tmpl \
  home/dot_vimrc \
  home/dot_tmux.conf \
  home/dot_editorconfig \
  home/dot_config/starship.toml \
  home/dot_psqlrc \
  home/dot_my.cnf \
  home/dot_sqliterc \
  plugins.lock \
  binaries.env; do
  test -f "${REPO_ROOT}/${req}" || { echo "Missing ${req}" >&2; exit 1; }
done
echo "  [OK] All required files present"

echo "=== 5. Guard against chezmoi-special filenames inside vendored plugins ==="
BAD_VENDOR="$(
  find "${REPO_ROOT}/home/dot_local/share/zsh-plugins" "${REPO_ROOT}/home/dot_vim/pack/vendor/start" \
    \( -name 'run_*' -o -name 'modify_*' -o -name 'create_*' -o -name 'remove_*' \
       -o -name 'symlink_*' -o -name 'exact_*' -o -name 'private_*' \
       -o -name 'readonly_*' -o -name 'empty_*' -o -name 'executable_*' \
       -o -name 'encrypted_*' -o -name 'dot_*' -o -name '*.tmpl' \) 2>/dev/null || true
)"
if [ -n "${BAD_VENDOR}" ]; then
  echo "ERROR: vendored plugin contains chezmoi-special filename(s):" >&2
  echo "${BAD_VENDOR}" >&2
  exit 1
fi
echo "  [OK] No chezmoi-special filenames in vendored plugins"
