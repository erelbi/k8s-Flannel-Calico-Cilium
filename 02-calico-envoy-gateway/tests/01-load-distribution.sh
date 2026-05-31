#!/bin/bash
# Test 1: Yük Dağılımı — Calico + Envoy Gateway
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$(cd "$SCRIPT_DIR/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

SCENARIO="calico-envoy"
RESULTS_DIR="$(cd "$SCRIPT_DIR/../../results/$SCENARIO" && pwd)"
RESULT_FILE="$RESULTS_DIR/01-load-distribution.txt"
REQUEST_COUNT="${REQUEST_COUNT:-500}"

# Envoy Gateway'de IP gateway nesnesinde değil, service'te olur
GW_IP=$(kubectl get gateway test-gateway -n test-app \
  -o jsonpath='{.status.addresses[0].value}' 2>/dev/null)

if [[ -z "$GW_IP" ]]; then
  # Envoy Gateway bazen servis üzerinden IP alır
  GW_SVC=$(kubectl get svc -n envoy-gateway-system \
    -o jsonpath='{.items[0].status.loadBalancer.ingress[0].ip}' 2>/dev/null || echo "")
  GW_IP="${GW_SVC}"
fi

if [[ -z "$GW_IP" ]]; then
  echo "[!] Gateway IP bulunamadı."
  kubectl get gateway test-gateway -n test-app -o yaml
  exit 1
fi

echo "========================================"
echo " Test 1: Yük Dağılımı"
echo " Senaryo : $SCENARIO"
echo " Gateway : http://$GW_IP/"
echo " İstek   : $REQUEST_COUNT"
echo "========================================"

declare -A pod_hits
declare -A pod_ips
error_count=0

echo "İstekler gönderiliyor..."
for i in $(seq 1 "$REQUEST_COUNT"); do
  response=$(curl -s --max-time 5 "http://$GW_IP/" 2>/dev/null || echo "ERROR")
  if [[ "$response" == "ERROR" ]]; then
    ((error_count++))
    continue
  fi
  hostname=$(echo "$response" | grep "^Hostname:" | awk '{print $2}' | tr -d '\r')
  ip=$(echo "$response" | grep "^IP:" | head -1 | awk '{print $2}' | tr -d '\r')
  if [[ -n "$hostname" ]]; then
    pod_hits[$hostname]=$((${pod_hits[$hostname]:-0} + 1))
    pod_ips[$hostname]="${ip:-unknown}"
  fi
  if (( i % 100 == 0 )); then
    echo "  $i/$REQUEST_COUNT tamamlandı..."
  fi
done

total_hits=0
for count in "${pod_hits[@]}"; do
  total_hits=$((total_hits + count))
done
expected_per_pod=$(( total_hits / ${#pod_hits[@]} ))

{
  echo "========================================"
  echo " SONUÇ: Yük Dağılımı — $SCENARIO"
  echo " Tarih: $(date)"
  echo "========================================"
  echo ""
  echo "Toplam istek : $REQUEST_COUNT"
  echo "Başarılı     : $total_hits"
  echo "Hata         : $error_count"
  echo "Pod sayısı   : ${#pod_hits[@]}"
  echo "Beklenen/pod : $expected_per_pod"
  echo ""
  echo "--- Pod Dağılımı ---"
  for pod in $(echo "${!pod_hits[@]}" | tr ' ' '\n' | sort); do
    count=${pod_hits[$pod]}
    pct=$(awk "BEGIN {printf \"%.1f\", $count*100/$total_hits}")
    deviation=$(awk "BEGIN {printf \"%+.1f\", ($count-$expected_per_pod)*100/$expected_per_pod}")%
    echo "  $pod | ${pod_ips[$pod]} | $count istek | %$pct | sapma: $deviation"
  done
  echo ""
  if (( ${#pod_hits[@]} > 0 )); then
    max_hits=$(printf '%s\n' "${pod_hits[@]}" | sort -n | tail -1)
    min_hits=$(printf '%s\n' "${pod_hits[@]}" | sort -n | head -1)
    imbalance=$(awk "BEGIN {printf \"%.1f\", ($max_hits-$min_hits)*100/$total_hits*${#pod_hits[@]}}")
    echo "Dengesizlik oranı: %$imbalance"
    if awk "BEGIN {exit !($imbalance < 10)}"; then
      echo "Değerlendirme: ✓ İyi dağılım"
    elif awk "BEGIN {exit !($imbalance < 20)}"; then
      echo "Değerlendirme: ⚠ Orta dağılım"
    else
      echo "Değerlendirme: ✗ Kötü dağılım"
    fi
  fi
  echo "========================================"
} | tee "$RESULT_FILE"

echo ""
echo "[✓] Sonuç kaydedildi: $RESULT_FILE"
