#!/bin/bash
# Tüm testleri çalıştır — Flannel + Nginx Gateway Fabric
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$(cd "$SCRIPT_DIR/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

SCENARIO="flannel-nginx"
RESULTS_DIR="$(cd "$SCRIPT_DIR/../../results/$SCENARIO" && pwd)"

echo "=============================================="
echo " K8s CNI + Gateway API Karşılaştırma Testleri"
echo " Senaryo: Flannel + Nginx Gateway Fabric"
echo " Tarih  : $(date)"
echo "=============================================="
echo ""

# Uygulama durumunu kontrol et
echo "[*] Uygulama durumu kontrol ediliyor..."
kubectl rollout status deployment/whoami -n test-app --timeout=120s
echo ""

GW_IP=$(kubectl get gateway test-gateway -n test-app \
  -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || echo "")

if [[ -z "$GW_IP" ]]; then
  echo "[!] HATA: Gateway IP atanmamış!"
  echo "    kubectl get gateway test-gateway -n test-app"
  kubectl get gateway test-gateway -n test-app
  exit 1
fi

echo "[✓] Gateway IP: $GW_IP"
echo "[*] Bağlantı testi..."
if ! curl -sf "http://$GW_IP/" -o /dev/null; then
  echo "[!] HATA: Gateway'e ulaşılamıyor!"
  exit 1
fi
echo "[✓] Gateway erişilebilir"
echo ""

START_TIME=$(date +%s)

echo "--- Test 1: Yük Dağılımı başlıyor ---"
bash "$SCRIPT_DIR/01-load-distribution.sh"
echo ""

echo "--- Test 2: Throughput başlıyor ---"
bash "$SCRIPT_DIR/02-throughput.sh"
echo ""

echo "--- Test 3: Kaynak Tüketimi başlıyor ---"
bash "$SCRIPT_DIR/03-resource-usage.sh"
echo ""

END_TIME=$(date +%s)
ELAPSED=$(( END_TIME - START_TIME ))

echo "=============================================="
echo " Tüm testler tamamlandı!"
echo " Süre   : ${ELAPSED}s"
echo " Sonuçlar: $RESULTS_DIR/"
echo "=============================================="
ls -la "$RESULTS_DIR/"
