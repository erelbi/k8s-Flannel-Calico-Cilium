#!/bin/bash
# Test 3: Kaynak Tüketimi — Cilium + Native Gateway API
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$(cd "$SCRIPT_DIR/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

SCENARIO="cilium-gateway"
RESULTS_DIR="$(cd "$SCRIPT_DIR/../../results/$SCENARIO" && pwd)"
RESULT_FILE="$RESULTS_DIR/03-resource-usage.txt"
LOAD_DURATION=60
LOAD_CONCURRENCY=50
SAMPLE_INTERVAL=5
SAMPLES=$(( LOAD_DURATION / SAMPLE_INTERVAL ))

GW_IP=$(kubectl get gateway test-gateway -n test-app \
  -o jsonpath='{.status.addresses[0].value}' 2>/dev/null)
URL="http://$GW_IP/"

collect_metrics() {
  local label="$1"
  echo ""
  echo "=== $label ==="
  echo "-- Node Kaynakları --"
  kubectl top nodes 2>/dev/null || echo "(metrics-server gerekli)"
  echo ""
  echo "-- Cilium Pod'ları (kube-system) --"
  kubectl top pods -n kube-system 2>/dev/null | grep -E "NAME|cilium|envoy" || true
  echo ""
  echo "-- Test App Pod'ları --"
  kubectl top pods -n test-app 2>/dev/null || echo "Test app metrikleri alınamadı"
}

{
  echo "========================================"
  echo " SONUÇ: Kaynak Tüketimi — $SCENARIO"
  echo " Tarih: $(date)"
  echo "========================================"

  echo ""
  echo "=== Çalışan Cilium Pod'ları ==="
  kubectl get pods -n kube-system | grep -E "NAME|cilium|envoy"
  echo ""
  kubectl get pods -n test-app -o wide

  collect_metrics "BOŞ DURUM"

  echo ""
  echo "=== YÜK ALTINDA ÖLÇÜM (${LOAD_DURATION}s, concurrency=$LOAD_CONCURRENCY) ==="

  if command -v hey &>/dev/null; then
    hey -z "${LOAD_DURATION}s" -c "$LOAD_CONCURRENCY" -q 0 "$URL" &>/dev/null &
    HEY_PID=$!
  else
    (for _ in $(seq 1 "$LOAD_CONCURRENCY"); do
      while true; do curl -s "$URL" >/dev/null 2>&1; done &
     done; sleep "$LOAD_DURATION"; kill 0) &>/dev/null &
    HEY_PID=$!
  fi

  sleep 5

  for s in $(seq 1 "$SAMPLES"); do
    echo ""
    echo "--- Örnek $s/$SAMPLES ($(date +%H:%M:%S)) ---"
    kubectl top nodes 2>/dev/null || true
    kubectl top pods -n kube-system 2>/dev/null | grep -E "cilium|envoy" || true
    sleep "$SAMPLE_INTERVAL"
  done

  wait "$HEY_PID" 2>/dev/null || true

  sleep 5
  collect_metrics "SOĞUMA"

  echo ""
  echo "========================================"
  echo " Cilium Kaynak Özeti"
  echo "========================================"
  echo "-- Cilium DaemonSet (CNI) --"
  kubectl get daemonset cilium -n kube-system -o wide 2>/dev/null
  echo ""
  echo "-- Cilium Operator --"
  kubectl get deployment cilium-operator -n kube-system -o wide 2>/dev/null
  echo ""
  echo "-- Cilium Envoy (Gateway proxy) --"
  kubectl get pods -n test-app -l cilium.io/proxy-injected=true -o wide 2>/dev/null || \
    kubectl get pods -n test-app -o wide
  echo "========================================"
} | tee "$RESULT_FILE"

echo ""
echo "[✓] Sonuç kaydedildi: $RESULT_FILE"
