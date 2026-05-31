#!/bin/bash
# Gerekli araçları yükle: helm, hey, kubectl-top için metrics-server
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# ── Helm ──────────────────────────────────────────────────────────────────────
if ! command -v helm &>/dev/null; then
  echo "[+] Helm yükleniyor..."
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
else
  echo "[✓] Helm zaten kurulu: $(helm version --short)"
fi

# ── hey (HTTP yük test aracı) ────────────────────────────────────────────────
if ! command -v hey &>/dev/null; then
  echo "[+] hey yükleniyor..."
  HEY_URL="https://hey-release.s3.us-east-2.amazonaws.com/hey_linux_amd64"
  curl -sSLo /usr/local/bin/hey "$HEY_URL"
  chmod +x /usr/local/bin/hey
  echo "[✓] hey kuruldu: $(hey --version 2>&1 | head -1)"
else
  echo "[✓] hey zaten kurulu"
fi

# ── Helm repo'ları ────────────────────────────────────────────────────────────
helm repo add cilium          https://helm.cilium.io/ 2>/dev/null || true
helm repo add metallb         https://metallb.github.io/metallb 2>/dev/null || true
helm repo add projectcalico   https://docs.tigera.io/calico/charts 2>/dev/null || true
helm repo update
echo "[✓] Helm repo'ları güncellendi"

echo ""
echo "=== Araç kurulumu tamamlandı ==="
