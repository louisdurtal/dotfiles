#!/usr/bin/env bash
# Build a self-contained offline bundle:
#   dist/dotfiles-<os>-<arch>-<short-sha>.tgz
# Bundles pinned single-binaries (chezmoi, starship, uv, fq, dasel), the full vendored
# chezmoi source tree, and a standalone install-offline.sh (no Ansible required).
#
# Usage:
#   ./scripts/build-offline-bundle.sh [linux] [amd64|arm64]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../binaries.env
source "${REPO_ROOT}/binaries.env"

TARGET_OS="${1:-linux}"
TARGET_ARCH="${2:-amd64}"

if [ "${TARGET_OS}" != "linux" ]; then
  echo "Unsupported target OS '${TARGET_OS}' (currently supports: linux)" >&2
  exit 2
fi

case "${TARGET_ARCH}" in
  amd64)
    RUST_ARCH="x86_64"
    ;;
  arm64)
    RUST_ARCH="aarch64"
    ;;
  *)
    echo "Unsupported target arch '${TARGET_ARCH}' (supported: amd64, arm64)" >&2
    exit 2
    ;;
esac

SHORT_SHA="$(git -C "${REPO_ROOT}" rev-parse --short HEAD 2>/dev/null || echo 'dev')"
BUNDLE_NAME="dotfiles-${TARGET_OS}-${TARGET_ARCH}-${SHORT_SHA}"
OUT_DIR="${REPO_ROOT}/dist"
mkdir -p "${OUT_DIR}"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT
STAGE="${TMP_DIR}/${BUNDLE_NAME}"
mkdir -p "${STAGE}/bin" "${STAGE}/dotfiles"

sha256_verify() {
  local expected="$1"
  local file="$2"
  local actual
  if command -v sha256sum >/dev/null 2>&1; then
    actual="$(sha256sum "${file}" | awk '{print $1}')"
  else
    actual="$(shasum -a 256 "${file}" | awk '{print $1}')"
  fi
  if [ "${actual}" != "${expected}" ]; then
    echo "SHA256 mismatch for ${file}: expected=${expected} actual=${actual}" >&2
    exit 1
  fi
}

echo "=== Building ${BUNDLE_NAME}.tgz ==="

# 1. chezmoi
CHEZMOI_TAR="chezmoi_${CHEZMOI_VERSION}_${TARGET_OS}_${TARGET_ARCH}.tar.gz"
CHEZMOI_BASE="https://github.com/twpayne/chezmoi/releases/download/v${CHEZMOI_VERSION}"
echo "  -> chezmoi v${CHEZMOI_VERSION} (${TARGET_ARCH})"
curl -fsSL "${CHEZMOI_BASE}/${CHEZMOI_TAR}" -o "${TMP_DIR}/${CHEZMOI_TAR}"
curl -fsSL "${CHEZMOI_BASE}/chezmoi_${CHEZMOI_VERSION}_checksums.txt" -o "${TMP_DIR}/chezmoi.sums"
CHEZMOI_SHA="$(awk -v f="${CHEZMOI_TAR}" '$2 == f {print $1; exit}' "${TMP_DIR}/chezmoi.sums")"
sha256_verify "${CHEZMOI_SHA}" "${TMP_DIR}/${CHEZMOI_TAR}"
tar -xzf "${TMP_DIR}/${CHEZMOI_TAR}" -C "${STAGE}/bin" chezmoi
chmod 0755 "${STAGE}/bin/chezmoi"

# 2. starship (musl static binary)
STARSHIP_TAR="starship-${RUST_ARCH}-unknown-linux-musl.tar.gz"
STARSHIP_BASE="https://github.com/starship/starship/releases/download/v${STARSHIP_VERSION}"
echo "  -> starship v${STARSHIP_VERSION} (${RUST_ARCH}-musl)"
curl -fsSL "${STARSHIP_BASE}/${STARSHIP_TAR}" -o "${TMP_DIR}/${STARSHIP_TAR}"
STARSHIP_SHA="$(curl -fsSL "${STARSHIP_BASE}/${STARSHIP_TAR}.sha256" | awk '{print $1}')"
sha256_verify "${STARSHIP_SHA}" "${TMP_DIR}/${STARSHIP_TAR}"
tar -xzf "${TMP_DIR}/${STARSHIP_TAR}" -C "${STAGE}/bin" starship
chmod 0755 "${STAGE}/bin/starship"

# 3. uv (musl static binary)
UV_TAR="uv-${RUST_ARCH}-unknown-linux-musl.tar.gz"
UV_BASE="https://github.com/astral-sh/uv/releases/download/${UV_VERSION}"
echo "  -> uv ${UV_VERSION} (${RUST_ARCH}-musl)"
curl -fsSL "${UV_BASE}/${UV_TAR}" -o "${TMP_DIR}/${UV_TAR}"
UV_SHA="$(curl -fsSL "${UV_BASE}/${UV_TAR}.sha256" | awk '{print $1}')"
sha256_verify "${UV_SHA}" "${TMP_DIR}/${UV_TAR}"
mkdir -p "${TMP_DIR}/uv-extract"
tar -xzf "${TMP_DIR}/${UV_TAR}" -C "${TMP_DIR}/uv-extract"
cp "${TMP_DIR}/uv-extract"/uv-*/uv "${STAGE}/bin/uv"
cp "${TMP_DIR}/uv-extract"/uv-*/uvx "${STAGE}/bin/uvx"
chmod 0755 "${STAGE}/bin/uv" "${STAGE}/bin/uvx"

# 4. fq
FQ_TAR="fq_${FQ_VERSION}_${TARGET_OS}_${TARGET_ARCH}.tar.gz"
FQ_BASE="https://github.com/wader/fq/releases/download/v${FQ_VERSION}"
echo "  -> fq v${FQ_VERSION} (${TARGET_ARCH})"
curl -fsSL "${FQ_BASE}/${FQ_TAR}" -o "${TMP_DIR}/${FQ_TAR}"
curl -fsSL "${FQ_BASE}/checksums.txt" -o "${TMP_DIR}/fq.sums"
FQ_SHA="$(awk -v f="${FQ_TAR}" '$2 == f {print $1; exit}' "${TMP_DIR}/fq.sums")"
sha256_verify "${FQ_SHA}" "${TMP_DIR}/${FQ_TAR}"
tar -xzf "${TMP_DIR}/${FQ_TAR}" -C "${STAGE}/bin" fq
chmod 0755 "${STAGE}/bin/fq"

# 5. dasel (v3.x publishes digests via GitHub Releases API rather than checksums.txt)
DASEL_BIN="dasel_${TARGET_OS}_${TARGET_ARCH}"
DASEL_BASE="https://github.com/TomWright/dasel/releases/download/v${DASEL_VERSION}"
echo "  -> dasel v${DASEL_VERSION} (${TARGET_ARCH})"
curl -fsSL "${DASEL_BASE}/${DASEL_BIN}" -o "${TMP_DIR}/${DASEL_BIN}"
DASEL_DIGEST="$(
  curl -fsSL "https://api.github.com/repos/TomWright/dasel/releases/tags/v${DASEL_VERSION}" 2>/dev/null \
    | python3 -c "import json,sys; d=json.load(sys.stdin); print(next((a.get('digest','') for a in d.get('assets',[]) if a.get('name')=='${DASEL_BIN}'), ''))" 2>/dev/null \
    || true
)"
if [ "${DASEL_DIGEST#sha256:}" != "${DASEL_DIGEST}" ]; then
  sha256_verify "${DASEL_DIGEST#sha256:}" "${TMP_DIR}/${DASEL_BIN}"
fi
cp "${TMP_DIR}/${DASEL_BIN}" "${STAGE}/bin/dasel"
chmod 0755 "${STAGE}/bin/dasel"

# 5. Copy dotfiles source tree (.chezmoiroot + home/)
cp "${REPO_ROOT}/.chezmoiroot" "${STAGE}/dotfiles/.chezmoiroot"
cp -R "${REPO_ROOT}/home" "${STAGE}/dotfiles/home"
cp "${REPO_ROOT}/plugins.lock" "${STAGE}/plugins.lock"
cp "${REPO_ROOT}/binaries.env" "${STAGE}/binaries.env"

# 6. Write standalone offline installer (zero Ansible, zero internet required)
cat > "${STAGE}/install-offline.sh" <<'EOF'
#!/bin/sh
# Standalone airgap installer for dotfiles + bundled single-binaries.
# Usage:
#   ./install-offline.sh [--bin-dir DIR] [--no-bins] [--dry-run]
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BIN_DIR="${HOME}/.local/bin"
INSTALL_BINS=1
DRY_RUN=0

if [ "$(id -u)" -eq 0 ]; then
  BIN_DIR="/usr/local/bin"
fi

while [ "$#" -gt 0 ]; do
  case "$1" in
    --bin-dir)
      BIN_DIR="${2:?Missing directory}"
      shift 2
      ;;
    --no-bins)
      INSTALL_BINS=0
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      printf 'Usage: %s [--bin-dir DIR] [--no-bins] [--dry-run]\n' "$(basename "$0")"
      exit 0
      ;;
    *)
      printf 'Unknown option: %s\n' "$1" >&2
      exit 2
      ;;
  esac
done

CHEZMOI_BIN="${SCRIPT_DIR}/bin/chezmoi"
if [ "${INSTALL_BINS}" -eq 1 ]; then
  if [ "${DRY_RUN}" -eq 1 ]; then
    printf '[dry-run] Would install binaries into %s\n' "${BIN_DIR}"
  else
    mkdir -p "${BIN_DIR}"
    for b in chezmoi starship uv uvx fq dasel; do
      if [ -f "${SCRIPT_DIR}/bin/${b}" ]; then
        cp "${SCRIPT_DIR}/bin/${b}" "${BIN_DIR}/${b}"
        chmod 0755 "${BIN_DIR}/${b}"
      fi
    done
    CHEZMOI_BIN="${BIN_DIR}/chezmoi"
  fi
fi

if [ "${DRY_RUN}" -eq 1 ]; then
  "${CHEZMOI_BIN}" init --source "${SCRIPT_DIR}/dotfiles" --apply --dry-run --verbose
else
  mkdir -p "${HOME}"
  "${CHEZMOI_BIN}" init --source "${SCRIPT_DIR}/dotfiles" --apply --force
  printf 'Offline dotfiles installation complete (bins=%s).\n' "${BIN_DIR}"
fi
EOF
chmod 0755 "${STAGE}/install-offline.sh"

TARBALL="${OUT_DIR}/${BUNDLE_NAME}.tgz"
tar -C "${TMP_DIR}" -czf "${TARBALL}" "${BUNDLE_NAME}"
if command -v sha256sum >/dev/null 2>&1; then
  (cd "${OUT_DIR}" && sha256sum "${BUNDLE_NAME}.tgz" > "${BUNDLE_NAME}.tgz.sha256")
else
  (cd "${OUT_DIR}" && shasum -a 256 "${BUNDLE_NAME}.tgz" > "${BUNDLE_NAME}.tgz.sha256")
fi
echo "Built: ${TARBALL}"
