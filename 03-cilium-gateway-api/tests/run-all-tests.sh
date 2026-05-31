#!/bin/bash
# Tüm testleri çalıştır — Cilium + Native Gateway API
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$(cd "$SCRIPT_DIR/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

SCENARIO="cilium-gateway"
RESULTS_DIR="$(cd "$SCRIPT_DIR/../../results/$SCENARIO" && pwd)"

echo "=============================================="
echo " K8s CNI + Gateway API Karşılaştırma Testleri"
echo " Senaryo: Cilium + Native Gateway API"
echo " Tarih  : $(date)"
echo "=============================================="
echo ""

kubectl rollout status deployment/whoami -n test-app --timeout=120s
echo ""

GW_IP=$(kubectl get gateway test-gateway -n test-app \
  -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || echo "")

if [[ -z "$GW_IP" ]]; then
  echo "[!] HATA: Gateway IP atanmamış!"
  kubectl get gateway test-gateway -n test-app
  exit 1
fi

echo "[✓] Gateway IP: $GW_IP"
if ! curl -sf "http://$GW_IP/" -o /dev/null; then
  echo "[!] HATA: Gateway'e ulaşılamıyor!"; exit 1
fi
echo "[✓] Gateway erişilebilir"
echo ""

START_TIME=$(date +%s)

bash "$SCRIPT_DIR/01-load-distribution.sh"
echo ""
bash "$SCRIPT_DIR/02-throughput.sh"
echo ""
bash "$SCRIPT_DIR/03-resource-usage.sh"
echo ""

END_TIME=$(date +%s)
ELAPSED=$(( END_TIME - START_TIME ))

echo "=============================================="
echo " Tüm testler tamamlandı! Süre: ${ELAPSED}s"
echo " Sonuçlar: $RESULTS_DIR/"
echo "=============================================="
ls -la "$RESULTS_DIR/"
