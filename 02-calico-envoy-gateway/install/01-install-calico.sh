#!/bin/bash
# Calico (Tigera Operator) kurulumu
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$(cd "$SCRIPT_DIR/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

CALICO_VERSION="v3.29.1"

echo "[+] Tigera Operator ($CALICO_VERSION) kuruluyor..."
kubectl create -f "https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests/tigera-operator.yaml"

echo "[+] Operator hazır olması bekleniyor..."
kubectl rollout status deployment/tigera-operator -n tigera-operator --timeout=120s

echo "[+] Calico custom resource'ları uygulanıyor..."
kubectl apply -f "$SCRIPT_DIR/calico-custom-resources.yaml"

echo "[+] Calico node'larının hazır olması bekleniyor (2-3 dakika)..."
# calico-node DaemonSet hazır olana kadar bekle
for i in $(seq 1 24); do
  ready=$(kubectl get daemonset calico-node -n calico-system \
    -o jsonpath='{.status.numberReady}' 2>/dev/null || echo "0")
  desired=$(kubectl get daemonset calico-node -n calico-system \
    -o jsonpath='{.status.desiredNumberScheduled}' 2>/dev/null || echo "1")
  if [[ "$ready" == "$desired" && "$desired" != "0" ]]; then
    echo "[✓] calico-node: $ready/$desired hazır"
    break
  fi
  echo "  calico-node: $ready/$desired hazır, bekleniyor... ($((i*10))s)"
  sleep 10
done

echo ""
kubectl get pods -n calico-system
kubectl get pods -n calico-apiserver 2>/dev/null || true

echo ""
echo "[✓] Calico kurulumu tamamlandı"

# Calico sürüm kontrolü
kubectl get clusterinformation default -o jsonpath='{.spec.calicoVersion}' 2>/dev/null && echo "" || true
