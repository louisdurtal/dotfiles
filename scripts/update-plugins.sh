#!/usr/bin/env bash
# Manually fetch/update vendored Zsh and Vim plugins listed in plugins.lock.
# Usage:
#   ./scripts/update-plugins.sh            # install pinned commits (or resolve UNPINNED entries)
#   ./scripts/update-plugins.sh --refresh  # advance all entries to latest commit on their tracked ref
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOCK_FILE="${REPO_ROOT}/plugins.lock"

REFRESH=0
if [ "${1:-}" = "--refresh" ]; then
  REFRESH=1
elif [ -n "${1:-}" ]; then
  echo "Usage: $0 [--refresh]" >&2
  exit 2
fi

command -v git >/dev/null 2>&1 || { echo "Error: git is required" >&2; exit 1; }

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT
NEW_LOCK="${TMP_DIR}/plugins.lock"

while IFS= read -r line || [ -n "${line}" ]; do
  case "${line}" in
    ""|\#*)
      printf '%s\n' "${line}" >> "${NEW_LOCK}"
      continue
      ;;
  esac

  read -r kind name url ref commit <<< "${line}"
  case "${kind}" in
    zsh)
      dest="${REPO_ROOT}/home/dot_local/share/zsh-plugins/${name}"
      ;;
    vim)
      dest="${REPO_ROOT}/home/dot_vim/pack/vendor/start/${name}"
      ;;
    *)
      echo "Unknown plugin kind '${kind}' in plugins.lock" >&2
      exit 1
      ;;
  esac

  clone_dir="${TMP_DIR}/${kind}-${name}"
  if [ "${REFRESH}" -eq 1 ] || [ "${commit}" = "UNPINNED" ]; then
    echo "=== [${kind}] ${name}: fetching ref '${ref}' from ${url} ==="
    git clone --depth 1 --branch "${ref}" --single-branch "${url}" "${clone_dir}" >/dev/null 2>&1
  else
    echo "=== [${kind}] ${name}: fetching pinned commit ${commit} from ${url} ==="
    git init -q "${clone_dir}"
    git -C "${clone_dir}" remote add origin "${url}"
    git -C "${clone_dir}" fetch --depth 1 origin "${commit}" >/dev/null 2>&1
    git -C "${clone_dir}" checkout -q FETCH_HEAD
  fi

  resolved="$(git -C "${clone_dir}" rev-parse HEAD)"
  echo "  -> pinned ${resolved}"

  rm -rf "${dest}"
  mkdir -p "${dest}"
  # Copy files without .git, CI metadata, test suites, or chezmoi-special filenames
  # (e.g. `run_*` would be executed by chezmoi as a lifecycle script on `chezmoi apply`!)
  tar -C "${clone_dir}" \
    --exclude='.git' \
    --exclude='.github' \
    --exclude='.gitattributes' \
    --exclude='.gitignore' \
    --exclude='test' \
    --exclude='tests' \
    --exclude='t' \
    --exclude='run_*' \
    --exclude='modify_*' \
    --exclude='create_*' \
    --exclude='remove_*' \
    --exclude='symlink_*' \
    --exclude='*.tmpl' \
    -cf - . | tar -C "${dest}" -xf -

  printf '%s %s %s %s %s\n' "${kind}" "${name}" "${url}" "${ref}" "${resolved}" >> "${NEW_LOCK}"
done < "${LOCK_FILE}"

mv "${NEW_LOCK}" "${LOCK_FILE}"
echo "Updated vendored plugins and recorded exact commits in ${LOCK_FILE}."
