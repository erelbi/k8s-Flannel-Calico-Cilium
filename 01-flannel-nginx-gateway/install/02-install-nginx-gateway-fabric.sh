#!/bin/bash
# Nginx Gateway Fabric kurulumu (Flannel CNI ile birlikte)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$(cd "$SCRIPT_DIR/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

NGF_VERSION="1.4.0"

echo "=== Nginx Gateway Fabric Kurulumu ==="
echo "CNI: Flannel (zaten kurulu)"
echo "Gateway: Nginx Gateway Fabric v$NGF_VERSION"
echo ""

# 1. MetalLB kur (LoadBalancer IP için)
echo "[1/3] MetalLB kuruluyor..."
bash "$SCRIPT_DIR/../../00-prerequisites/install-metallb.sh"

# 2. Gateway API CRD'leri kur
echo "[2/3] Gateway API CRD'leri kuruluyor..."
bash "$SCRIPT_DIR/01-install-gateway-api-crds.sh"

# 3. Nginx Gateway Fabric kur
echo "[3/3] Nginx Gateway Fabric kuruluyor..."
helm upgrade --install ngf \
  oci://ghcr.io/nginxinc/charts/nginx-gateway-fabric \
  --version "$NGF_VERSION" \
  --namespace nginx-gateway \
  --create-namespace \
  -f "$SCRIPT_DIR/nginx-gateway-values.yaml" \
  --wait --timeout 180s

echo ""
echo "[✓] Nginx Gateway Fabric hazır"
kubectl get pods -n nginx-gateway
kubectl get svc -n nginx-gateway
echo ""

GW_IP=$(kubectl get svc -n nginx-gateway -o jsonpath='{.items[0].status.loadBalancer.ingress[0].ip}' 2>/dev/null || echo "Henüz atanmadı")
echo "Gateway IP: $GW_IP"

echo ""
echo "=== Sıradaki adım: Test uygulamasını deploy et ==="
echo "  kubectl apply -k $SCRIPT_DIR/../app/"
