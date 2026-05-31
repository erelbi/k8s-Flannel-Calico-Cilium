#!/bin/bash
# Test 3: Kaynak Tüketimi — CNI ve Gateway pod'larının CPU/Memory kullanımı
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$(cd "$SCRIPT_DIR/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

SCENARIO="flannel-nginx"
RESULTS_DIR="$(cd "$SCRIPT_DIR/../../results/$SCENARIO" && pwd)"
RESULT_FILE="$RESULTS_DIR/03-resource-usage.txt"

# Test parametreleri
LOAD_DURATION=60         # saniye yük altında ölç
LOAD_CONCURRENCY=50      # yük testi için eşzamanlılık
SAMPLE_INTERVAL=5        # saniyede bir örnek al
SAMPLES=$(( LOAD_DURATION / SAMPLE_INTERVAL ))

GW_IP=$(kubectl get gateway test-gateway -n test-app \
  -o jsonpath='{.status.addresses[0].value}' 2>/dev/null)

if [[ -z "$GW_IP" ]]; then
  echo "[!] Gateway IP bulunamadı."
  exit 1
fi

URL="http://$GW_IP/"

echo "========================================"
echo " Test 3: Kaynak Tüketimi"
echo " Senaryo : $SCENARIO"
echo "========================================"

collect_metrics() {
  local label="$1"
  echo ""
  echo "=== $label ==="
  echo "-- Node Kaynakları --"
  kubectl top nodes 2>/dev/null || echo "(metrics-server gerekli)"
  echo ""
  echo "-- Flannel Pod'ları --"
  kubectl top pods -n kube-system -l app=flannel 2>/dev/null || true
  kubectl top pods -n kube-system --selector='app=flannel' 2>/dev/null || \
    kubectl top pods -n kube-system 2>/dev/null | grep flannel || echo "Flannel metrikleri alınamadı"
  echo ""
  echo "-- Nginx Gateway Pod'ları --"
  kubectl top pods -n nginx-gateway 2>/dev/null || echo "Nginx Gateway metrikleri alınamadı"
  echo ""
  echo "-- Test App Pod'ları --"
  kubectl top pods -n test-app 2>/dev/null || echo "Test app metrikleri alınamadı"
}

{
  echo "========================================"
  echo " SONUÇ: Kaynak Tüketimi — $SCENARIO"
  echo " Tarih: $(date)"
  echo "========================================"

  # Pod listesi
  echo ""
  echo "=== Çalışan Pod'lar ==="
  kubectl get pods -n kube-system -l app=flannel -o wide
  echo ""
  kubectl get pods -n nginx-gateway -o wide
  echo ""
  kubectl get pods -n test-app -o wide

  # Boşta ölçüm
  echo ""
  collect_metrics "BOŞ DURUM (yük öncesi)"

  # Yük altında ölçüm
  echo ""
  echo "=== YÜK ALTINDA ÖLÇÜM (${LOAD_DURATION}s, concurrency=$LOAD_CONCURRENCY) ==="

  if command -v hey &>/dev/null; then
    hey -z "${LOAD_DURATION}s" -c "$LOAD_CONCURRENCY" -q 0 "$URL" &>/dev/null &
    HEY_PID=$!
  else
    # hey yoksa curl döngüsü
    (
      for _ in $(seq 1 "$LOAD_CONCURRENCY"); do
        while true; do curl -s "$URL" > /dev/null 2>&1; done &
      done
      sleep "$LOAD_DURATION"
      kill 0
    ) &>/dev/null &
    HEY_PID=$!
  fi

  sleep 5  # yük başlaması için bekle

  for s in $(seq 1 "$SAMPLES"); do
    echo ""
    echo "--- Örnek $s/$SAMPLES ($(date +%H:%M:%S)) ---"
    kubectl top nodes 2>/dev/null || true
    kubectl top pods -n nginx-gateway 2>/dev/null || true
    sleep "$SAMPLE_INTERVAL"
  done

  wait "$HEY_PID" 2>/dev/null || true

  # Yük sonrası ölçüm
  sleep 5
  collect_metrics "SOĞUMA (yük sonrası)"

  echo ""
  echo "========================================"
  echo " CNI Kaynak Özeti (kube-system)"
  echo "========================================"
  kubectl top pods -n kube-system 2>/dev/null | grep -E "NAME|flannel|proxy|coredns" || true

  echo ""
  echo "========================================"
} | tee "$RESULT_FILE"

echo ""
echo "[✓] Sonuç kaydedildi: $RESULT_FILE"
