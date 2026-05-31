#!/bin/bash
# Envoy Gateway kurulumu (Calico CNI ile birlikte)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$(cd "$SCRIPT_DIR/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

EG_VERSION="v1.2.4"

echo "=== Envoy Gateway Kurulumu ==="
echo "CNI    : Calico"
echo "Gateway: Envoy Gateway $EG_VERSION"
echo ""

# 1. MetalLB kur
echo "[1/3] MetalLB kuruluyor..."
bash "$SCRIPT_DIR/../../00-prerequisites/install-metallb.sh"

# 2. Envoy Gateway kur (Gateway API CRD'leri de dahil)
echo "[2/3] Envoy Gateway kuruluyor..."
helm upgrade --install eg \
  oci://docker.io/envoyproxy/gateway-helm \
  --version "$EG_VERSION" \
  --namespace envoy-gateway-system \
  --create-namespace \
  --wait --timeout 180s

echo "[3/3] Envoy Gateway GatewayClass hazır olması bekleniyor..."
for i in $(seq 1 12); do
  accepted=$(kubectl get gatewayclass eg \
    -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || echo "False")
  if [[ "$accepted" == "True" ]]; then
    echo "[✓] GatewayClass 'eg' hazır"
    break
  fi
  echo "  GatewayClass bekleniyor... ($((i*5))s)"
  sleep 5
done

echo ""
kubectl get pods -n envoy-gateway-system
kubectl get gatewayclass

echo ""
echo "[✓] Envoy Gateway kurulumu tamamlandı"
echo ""
echo "=== Sıradaki adım: Test uygulamasını deploy et ==="
echo "  kubectl apply -k $SCRIPT_DIR/../app/"
