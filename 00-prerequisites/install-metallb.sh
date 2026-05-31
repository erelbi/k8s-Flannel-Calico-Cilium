#!/bin/bash
# MetalLB L2 mode kurulumu — tüm test senaryoları için ortak
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$SCRIPT_DIR/../kubeconfig-talos-ev-test.yaml}"

METALLB_VERSION="v0.14.8"

echo "[+] MetalLB $METALLB_VERSION kuruluyor..."
helm upgrade --install metallb metallb/metallb \
  --namespace metallb-system \
  --create-namespace \
  --version "$METALLB_VERSION" \
  --wait --timeout 120s

echo "[+] IP Address Pool ve L2Advertisement yapılandırılıyor..."
sleep 5  # webhook hazır olması için bekle
kubectl apply -f "$SCRIPT_DIR/metallb-config.yaml"

echo "[✓] MetalLB hazır"
kubectl get ipaddresspool -n metallb-system
kubectl get l2advertisement -n metallb-system
