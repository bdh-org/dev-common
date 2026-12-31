#!/usr/bin/env bash
# setup-python-dev.sh - Python development tools setup
# Source this script from your project's .devcontainer/setup.sh
#
# Usage:
#   source "$COMMON/setup-python-dev.sh"                    # base packages only
#   source "$COMMON/setup-python-dev.sh" "conda-packages.txt"  # with project packages
#
# Requires: setup-base.sh to have run first (Miniforge installed)
# Installs: ruff, pytest, pytest-cov, ipykernel, jupyterlab, pipreqs

set -euo pipefail

MINIFORGE_DIR="$HOME/miniforge3"
COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_PACKAGES="${1:-}"

export PATH="$MINIFORGE_DIR/bin:$PATH"

# -----------------------------------------------------------------------------
# Install base conda packages (shared across all projects)
# -----------------------------------------------------------------------------
echo "==> Installing base conda packages..."
conda install -y --file "$COMMON_DIR/base-conda-packages.txt"

# -----------------------------------------------------------------------------
# Install project-specific conda packages (if provided)
# -----------------------------------------------------------------------------
if [ -n "$PROJECT_PACKAGES" ] && [ -f "$PROJECT_PACKAGES" ]; then
  echo "==> Installing project conda packages from $PROJECT_PACKAGES..."
  # conda holds the base packages above at their installed versions, which a
  # project's own packages can conflict with (pytorch-gpu does). --update-deps
  # lets it move them (bdh-org/dev-common#433).
  if ! conda install -y --file "$PROJECT_PACKAGES"; then
    echo "==> Retrying, letting conda change the base packages' versions..."
    conda install -y --update-deps --file "$PROJECT_PACKAGES"
  fi
fi

# -----------------------------------------------------------------------------
# Install dev tools via conda
# -----------------------------------------------------------------------------
echo "==> Installing Python dev tools..."
# Ruff is PINNED from RUFF_VERSION so a devcontainer and CI format identically.
# `ruff format` output changes between patch releases, so an unpinned install makes
# `make format-check` passing locally predict nothing about CI -- caught by
# finzeug/ferret#41, where a locally-clean tree reported 2 files to reformat on its
# first CI run (dev-common 0.16.0 vs CI 0.16.3).
RUFF_V="$(tr -d '[:space:]' < "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/RUFF_VERSION" 2>/dev/null || true)"
[ -n "$RUFF_V" ] || { echo "!! RUFF_VERSION missing -- refusing to install an unpinned formatter" >&2; exit 1; }
echo "==> pinned ruff: ${RUFF_V}"
# ruff via PIP for the same reason CI does: conda-forge lags PyPI, so a pin conda
# cannot satisfy fails outright, and all three environments must resolve the same
# binary or a format gate is meaningless.
conda install -y pytest pytest-cov ipykernel jupyterlab pipreqs
pip install --quiet "ruff==${RUFF_V}"

# Drop the package cache: every tarball and extracted package above stays in
# ~/miniforge3/pkgs otherwise -- 1.49 GB measured in the home-infra container.
# `-a` removes only packages no env links to, so installed envs are untouched; a
# later install re-downloads instead (bdh-org/dev-common#263).
echo "==> Cleaning conda package cache..."
conda clean -a -y --quiet

echo "==> Python dev setup complete"
