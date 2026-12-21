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
  home/dot_config/stern/config.yaml \
  home/dot_kube/switch-config.yaml \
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

if command -v zsh >/dev/null 2>&1; then
  echo "=== 6. Zsh template syntax & ZLE abbreviation tests ==="
  RENDERED_ZSHRC="${TMP_DIR}/zshrc"
  awk '
    /^\{\{- if eq \.chezmoi\.os "darwin" \}\}$/ { skip=1; next }
    /^\{\{- else \}\}$/ { skip=0; next }
    /^\{\{- end \}\}$/ { skip=0; next }
    !skip { print }
  ' "${REPO_ROOT}/home/dot_zshrc.tmpl" > "${RENDERED_ZSHRC}"
  zsh -n "${RENDERED_ZSHRC}"
  echo "  [OK] zsh -n dot_zshrc.tmpl (linux render)"

  # Functional verification of ZLE abbreviation expander & Talos prompt sync
  ABBR_SNIPPET="${TMP_DIR}/abbr_funcs.zsh"
  awk '/^typeset -gA _DOTFILES_CMD_ABBR=/,/^_dotfiles_expand_abbr_space\(\)/ { if ($0 !~ /^_dotfiles_expand_abbr_space/) print }' "${RENDERED_ZSHRC}" > "${ABBR_SNIPPET}"
  awk '/^_DOTFILES_LAST_TALOSCONFIG=/,/^precmd_functions\+=\(_dotfiles_sync_talos_prompt\)/ { if ($0 !~ /^precmd_functions/) print }' "${RENDERED_ZSHRC}" >> "${ABBR_SNIPPET}"
  zsh -fc '
    set -eu
    source "$1"

    LBUFFER="kgp"; _dotfiles_expand_abbr; [[ "$LBUFFER" == "kubectl get pods" ]]
    LBUFFER="  kgpvc"; _dotfiles_expand_abbr; [[ "$LBUFFER" == "  kubectl get pvc" ]]
    LBUFFER="echo hi; kgpa"; _dotfiles_expand_abbr; [[ "$LBUFFER" == "echo hi; kubectl get pods -A" ]]
    LBUFFER="echo kgp"; ! _dotfiles_expand_abbr && [[ "$LBUFFER" == "echo kgp" ]]
    LBUFFER="kubectl run x kdr"; _dotfiles_expand_abbr; [[ "$LBUFFER" == "kubectl run x --dry-run=client -o yaml" ]]
    LBUFFER="kubectl delete pod x know"; _dotfiles_expand_abbr; [[ "$LBUFFER" == "kubectl delete pod x --force --grace-period=0" ]]

    TFILE="$2/talos.yaml"
    printf "context: base\n" > "$TFILE"
    TALOSCONFIG="$TFILE" _dotfiles_sync_talos_prompt
    [[ "${_DOTFILES_TALOS_CTX:-}" == "base" ]]
    unset TALOSCONFIG
    _dotfiles_sync_talos_prompt
    [[ -z "${_DOTFILES_TALOS_CTX:-}" ]]
  ' _ "${ABBR_SNIPPET}" "${TMP_DIR}"
  echo "  [OK] ZLE abbreviations & Talos prompt sync functional tests passed"
else
  echo "=== 6. zsh (not installed locally; skipped) ==="
fi
