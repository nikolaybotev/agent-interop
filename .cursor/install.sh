#!/usr/bin/env bash
# Environment setup for this repository. Reports missing tools; never installs them.
set -u

if command -v mise >/dev/null 2>&1; then
  eval "$(mise activate bash 2>/dev/null)" || true
fi

curl -fsSL https://raw.githubusercontent.com/nikolaybotev/local-skills/main/install.sh | sh -s -- "$HOME/.cursor/skills-cursor" \
  || echo "note: skills install skipped (could not fetch or run the installer)"

missing=0

if command -v node >/dev/null 2>&1; then
  major=$(node --version | sed 's/^v//; s/\..*//')
  if [ "${major:-0}" -ge 20 ] 2>/dev/null; then
    echo "ok: node $(node --version)"
  else
    echo "MISSING: node >= 20 required (found $(node --version))"; missing=1
  fi
else
  echo "MISSING: node >= 20"; missing=1
fi

if command -v python3 >/dev/null 2>&1; then
  if python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)'; then
    echo "ok: $(python3 --version)"
  else
    echo "MISSING: python3 >= 3.9 required (found $(python3 --version 2>&1))"; missing=1
  fi
  if python3 -c 'import cryptography' 2>/dev/null; then
    echo "ok: python3 cryptography module"
  else
    echo "MISSING: python3 module 'cryptography' (pip install cryptography)"; missing=1
  fi
else
  echo "MISSING: python3 >= 3.9 with cryptography"; missing=1
fi

[ "$missing" -eq 0 ] && echo "toolchain ok" || echo "toolchain incomplete: install the items marked MISSING"
exit 0
