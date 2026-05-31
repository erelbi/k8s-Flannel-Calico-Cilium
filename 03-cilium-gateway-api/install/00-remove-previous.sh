#!/bin/bash
# Calico + Envoy Gateway temizliği (Cilium kurulumu öncesi)
set -euo pipefail

export KUBECONFIG="${KUBECONFIG:-$(cd "$(dirname "$0")/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

echo "========================================"
echo " Önceki Senaryo Temizliği"
echo " Kaldırılacak: Calico + Envoy Gateway"
echo " UYARI: Pod ağı geçici olarak kesilecek!"
echo "========================================"
read -p "Devam etmek istiyor musunuz? (evet/hayır): " confirm
[[ "$confirm" != "evet" ]] && { echo "İptal edildi."; exit 0; }

# 1. Test uygulamasını kaldır
echo "[1/5] Test uygulaması kaldırılıyor..."
kubectl delete namespace test-app --ignore-not-found --timeout=60s

# 2. Envoy Gateway kaldır
echo "[2/5] Envoy Gateway kaldırılıyor..."
helm uninstall eg -n envoy-gateway-system 2>/dev/null || true
kubectl delete namespace envoy-gateway-system --ignore-not-found --timeout=60s

# 3. MetalLB kaldır
echo "[3/5] MetalLB kaldırılıyor..."
kubectl delete -f "$(cd "$(dirname "$0")/../../.." && pwd)/00-prerequisites/metallb-config.yaml" \
  --ignore-not-found 2>/dev/null || true
helm uninstall metallb -n metallb-system 2>/dev/null || true
kubectl delete namespace metallb-system --ignore-not-found --timeout=60s

# 4. Calico (Tigera Operator) kaldır
echo "[4/5] Calico kaldırılıyor..."
kubectl delete -f https://raw.githubusercontent.com/projectcalico/calico/v3.29.1/manifests/tigera-operator.yaml \
  --ignore-not-found 2>/dev/null || true
# Custom resource'ları da temizle
kubectl delete installation default --ignore-not-found 2>/dev/null || true
kubectl delete apiserver default --ignore-not-found 2>/dev/null || true
kubectl delete namespace calico-system --ignore-not-found --timeout=120s 2>/dev/null || true
kubectl delete namespace tigera-operator --ignore-not-found --timeout=60s 2>/dev/null || true
kubectl delete namespace calico-apiserver --ignore-not-found --timeout=60s 2>/dev/null || true

# Calico CRD'lerini temizle
kubectl get crd -o name | grep "projectcalico.org\|crd.projectcalico.org" | \
  xargs kubectl delete --ignore-not-found 2>/dev/null || true

# 5. Node'ları yeniden başlat
echo "[5/5] Node'lar yeniden başlatılıyor (CNI temizliği için)..."
talosctl reboot -n 192.168.122.235,192.168.122.151 --wait=false 2>/dev/null || \
  echo "[!] talosctl reboot başarısız, node'ları manuel yeniden başlatın"

echo "[*] Node'ların Ready olması bekleniyor..."
sleep 45
kubectl wait node --all --for=condition=Ready --timeout=300s

echo ""
echo "[✓] Temizlik tamamlandı. Cilium kurulumuna geçilebilir."
