#!/bin/bash
# Test 2: Throughput — saniyede kaç istek işlenebiliyor?
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$(cd "$SCRIPT_DIR/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

SCENARIO="flannel-nginx"
RESULTS_DIR="$(cd "$SCRIPT_DIR/../../results/$SCENARIO" && pwd)"
RESULT_FILE="$RESULTS_DIR/02-throughput.txt"

# Test parametreleri
WARMUP_REQUESTS=200
WARMUP_CONCURRENCY=10
TEST_REQUESTS=5000
TEST_CONCURRENCY_LIST=(10 25 50 100)
TEST_DURATION=30  # saniye (hey -z ile süre bazlı test)

# Gateway IP'sini al
GW_IP=$(kubectl get gateway test-gateway -n test-app \
  -o jsonpath='{.status.addresses[0].value}' 2>/dev/null)

if [[ -z "$GW_IP" ]]; then
  echo "[!] Gateway IP bulunamadı."
  exit 1
fi

if ! command -v hey &>/dev/null; then
  echo "[!] 'hey' aracı bulunamadı. Önce 00-prerequisites/install-tools.sh çalıştırın."
  exit 1
fi

URL="http://$GW_IP/"

echo "========================================"
echo " Test 2: Throughput"
echo " Senaryo : $SCENARIO"
echo " Gateway : $URL"
echo "========================================"

# Isınma
echo "[+] Isınma ($WARMUP_REQUESTS istek, $WARMUP_CONCURRENCY eşzamanlı)..."
hey -n "$WARMUP_REQUESTS" -c "$WARMUP_CONCURRENCY" -q 0 "$URL" > /dev/null 2>&1 || true
sleep 2

{
  echo "========================================"
  echo " SONUÇ: Throughput — $SCENARIO"
  echo " Tarih: $(date)"
  echo " URL  : $URL"
  echo "========================================"
  echo ""

  for concurrency in "${TEST_CONCURRENCY_LIST[@]}"; do
    echo "--- Eşzamanlılık: $concurrency ---"
    echo "Süre bazlı test: ${TEST_DURATION}s, concurrency: $concurrency"
    hey -z "${TEST_DURATION}s" -c "$concurrency" "$URL" 2>&1
    echo ""
    sleep 3
  done

  echo "========================================"
  echo " Özet (${TEST_DURATION}s süre bazlı testler)"
  echo "========================================"
  echo ""
  for concurrency in "${TEST_CONCURRENCY_LIST[@]}"; do
    result=$(hey -z "${TEST_DURATION}s" -c "$concurrency" "$URL" 2>&1)
    rps=$(echo "$result" | grep "Requests/sec:" | awk '{print $2}')
    p99=$(echo "$result" | grep "99%%" | awk '{print $2}')
    p50=$(echo "$result" | grep "50%%" | awk '{print $2}')
    errors=$(echo "$result" | grep "\[4\|5" | awk '{sum+=$2} END {print sum+0}')
    echo "  Concurrency $concurrency: RPS=$rps | P50=$p50 | P99=$p99 | Hata=$errors"
  done
  echo ""
  echo "========================================"
} | tee "$RESULT_FILE"

echo ""
echo "[✓] Sonuç kaydedildi: $RESULT_FILE"
