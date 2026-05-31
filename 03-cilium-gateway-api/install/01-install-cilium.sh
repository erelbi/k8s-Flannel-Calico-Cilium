#!/bin/bash
# Cilium kurulumu — Native Gateway API desteğiyle
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$(cd "$SCRIPT_DIR/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

echo "=== Cilium + Native Gateway API Kurulumu ==="
echo ""

# Cilium sürümünü otomatik belirle (K8s 1.36 uyumlu en yeni sürüm)
# Kontrol: https://github.com/cilium/cilium/releases
CILIUM_VERSION="${CILIUM_VERSION:-}"

if [[ -z "$CILIUM_VERSION" ]]; then
  echo "[*] Uyumlu Cilium sürümü aranıyor..."
  # K8s 1.36 için en az Cilium 1.17+ gerekir
  # Güncel sürümü GitHub API'sinden al
  CILIUM_VERSION=$(curl -s "https://api.github.com/repos/cilium/cilium/releases/latest" \
    | grep '"tag_name"' | sed 's/.*"v\([^"]*\)".*/\1/' 2>/dev/null || echo "1.17.0")
  echo "[*] Tespit edilen Cilium sürümü: $CILIUM_VERSION"
fi

echo ""

# 1. Gateway API CRD'leri — Cilium Gateway API için deneysel CRD'ler gerekebilir
echo "[1/4] Gateway API CRD'leri kuruluyor..."
kubectl apply -f "https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.2.1/standard-install.yaml"
# Cilium bazı ReferenceGrant gibi deneysel CRD'lere de ihtiyaç duyabilir
kubectl apply -f "https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.2.1/experimental-install.yaml" \
  2>/dev/null || true

kubectl wait --for=condition=Established \
  crd/gatewayclasses.gateway.networking.k8s.io \
  crd/gateways.gateway.networking.k8s.io \
  crd/httproutes.gateway.networking.k8s.io \
  --timeout=60s

# 2. Cilium Helm repo
echo "[2/4] Helm repo güncelleniyor..."
helm repo add cilium https://helm.cilium.io/ 2>/dev/null || true
helm repo update

# 3. Cilium kur
echo "[3/4] Cilium v$CILIUM_VERSION kuruluyor..."
helm upgrade --install cilium cilium/cilium \
  --version "$CILIUM_VERSION" \
  --namespace kube-system \
  -f "$SCRIPT_DIR/cilium-values.yaml" \
  --wait --timeout 300s

echo "[4/4] Cilium hazır olması bekleniyor..."
kubectl rollout status daemonset/cilium -n kube-system --timeout=300s
kubectl rollout status deployment/cilium-operator -n kube-system --timeout=120s

echo ""
echo "=== Cilium Durum ==="
kubectl get pods -n kube-system | grep -E "cilium|envoy"
echo ""

# Cilium GatewayClass hazır olmasını bekle
echo "[*] GatewayClass 'cilium' bekleniyor..."
for i in $(seq 1 24); do
  accepted=$(kubectl get gatewayclass cilium \
    -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || echo "False")
  if [[ "$accepted" == "True" ]]; then
    echo "[✓] GatewayClass 'cilium' hazır"
    break
  fi
  echo "  GatewayClass bekleniyor... ($((i*5))s)"
  sleep 5
done

# 5. Cilium LB IPAM yapılandır (MetalLB yerine)
echo ""
echo "[+] Cilium L2 IP Pool yapılandırılıyor..."
kubectl apply -f - <<'EOF'
apiVersion: "cilium.io/v2alpha1"
kind: CiliumLoadBalancerIPPool
metadata:
  name: test-pool
spec:
  blocks:
  - cidr: "192.168.122.200/27"
---
apiVersion: "cilium.io/v2alpha1"
kind: CiliumL2AnnouncementPolicy
metadata:
  name: l2-policy
spec:
  interfaces:
  - eth0
  externalIPs: true
  loadBalancerIPs: true
EOF

echo ""
echo "[✓] Cilium + Gateway API kurulumu tamamlandı"
kubectl get gatewayclass

echo ""
echo "=== Sıradaki adım: Test uygulamasını deploy et ==="
echo "  kubectl apply -k $SCRIPT_DIR/../app/"
