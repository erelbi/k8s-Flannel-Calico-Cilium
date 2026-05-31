#!/bin/bash
# Flannel + Nginx Gateway Fabric temizliği (Calico kurulumu öncesi)
# UYARI: Bu işlem mevcut ağ bağlantısını kesecektir. Node'lar yeniden başlatılacak.
set -euo pipefail

export KUBECONFIG="${KUBECONFIG:-$(cd "$(dirname "$0")/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

echo "========================================"
echo " Önceki Senaryo Temizliği"
echo " Kaldırılacak: Flannel + Nginx Gateway Fabric"
echo " UYARI: Pod ağı geçici olarak kesilecek!"
echo "========================================"
echo ""
read -p "Devam etmek istiyor musunuz? (evet/hayır): " confirm
[[ "$confirm" != "evet" ]] && { echo "İptal edildi."; exit 0; }

# 1. Test uygulamasını kaldır
echo "[1/5] Test uygulaması kaldırılıyor..."
kubectl delete namespace test-app --ignore-not-found --timeout=60s

# 2. Nginx Gateway Fabric kaldır
echo "[2/5] Nginx Gateway Fabric kaldırılıyor..."
helm uninstall ngf -n nginx-gateway 2>/dev/null || true
kubectl delete namespace nginx-gateway --ignore-not-found --timeout=60s

# 3. MetalLB kaldır
echo "[3/5] MetalLB kaldırılıyor..."
kubectl delete -f "$(cd "$(dirname "$0")/../../.." && pwd)/00-prerequisites/metallb-config.yaml" \
  --ignore-not-found 2>/dev/null || true
helm uninstall metallb -n metallb-system 2>/dev/null || true
kubectl delete namespace metallb-system --ignore-not-found --timeout=60s

# 4. Gateway API CRD'lerini kaldır
echo "[4/5] Gateway API CRD'leri kaldırılıyor..."
kubectl delete -f "https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.2.1/standard-install.yaml" \
  --ignore-not-found 2>/dev/null || true

# 5. Flannel kaldır
echo "[5/5] Flannel kaldırılıyor..."
kubectl delete -n kube-system daemonset kube-flannel-ds --ignore-not-found 2>/dev/null || true
kubectl delete -n kube-system configmap kube-flannel-cfg --ignore-not-found 2>/dev/null || true
kubectl delete -n kube-system serviceaccount flannel --ignore-not-found 2>/dev/null || true
kubectl delete clusterrole flannel --ignore-not-found 2>/dev/null || true
kubectl delete clusterrolebinding flannel --ignore-not-found 2>/dev/null || true

echo ""
echo "========================================"
echo " Node'ları yeniden başlatılıyor..."
echo " (flannel.1, cni0 interface'leri temizlemek için)"
echo "========================================"
talosctl reboot -n 192.168.122.235,192.168.122.151 --wait=false 2>/dev/null || \
  echo "[!] talosctl ile reboot başarısız, node'ları manuel yeniden başlatın"

echo ""
echo "[*] Node'ların Ready olması bekleniyor (3-5 dakika sürebilir)..."
sleep 30
kubectl wait node --all --for=condition=Ready --timeout=300s

echo ""
echo "[✓] Temizlik tamamlandı. Calico kurulumuna geçilebilir."
