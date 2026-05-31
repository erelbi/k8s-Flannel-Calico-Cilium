#!/bin/bash
# Tüm senaryoların sonuçlarını karşılaştır ve özet rapor oluştur
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPORT_FILE="$SCRIPT_DIR/comparison-report.txt"

SCENARIOS=(
  "flannel-nginx:Flannel + Nginx Gateway Fabric"
  "calico-envoy:Calico + Envoy Gateway"
  "cilium-gateway:Cilium + Native Gateway API"
)

extract_rps() {
  local file="$1"
  local concurrency="$2"
  grep -A5 "Concurrency $concurrency:" "$file" 2>/dev/null | \
    grep "RPS=" | sed 's/.*RPS=\([0-9.]*\).*/\1/' || echo "N/A"
}

extract_p99() {
  local file="$1"
  local concurrency="$2"
  grep -A5 "Concurrency $concurrency:" "$file" 2>/dev/null | \
    grep "P99=" | sed 's/.*P99=\([0-9.ms]*\).*/\1/' || echo "N/A"
}

extract_imbalance() {
  local file="$1"
  grep "Dengesizlik oranı:" "$file" 2>/dev/null | \
    sed 's/.*%\([0-9.]*\).*/\1/' || echo "N/A"
}

{
  echo "================================================================"
  echo " KARŞILAŞTIRMA RAPORU: K8s CNI + Gateway API"
  echo " Tarih: $(date)"
  echo " Küme : Talos v1.13.0 / K8s v1.36.0 (1 master + 2 worker)"
  echo "================================================================"
  echo ""

  # ────────────────────────────────────────────────────────────────────
  echo "=== TEST 1: YÜK DAĞILIMI ==="
  echo ""
  printf "%-35s %15s %15s\n" "Senaryo" "Dengesizlik" "Değerlendirme"
  printf "%-35s %15s %15s\n" "-------" "-----------" "-------------"

  for entry in "${SCENARIOS[@]}"; do
    key="${entry%%:*}"
    name="${entry##*:}"
    file="$SCRIPT_DIR/$key/01-load-distribution.txt"
    if [[ -f "$file" ]]; then
      imb=$(extract_imbalance "$file")
      verdict=$(grep "Değerlendirme:" "$file" 2>/dev/null | tail -1 | sed 's/.*Değerlendirme: //' || echo "?")
      printf "%-35s %15s %15s\n" "$name" "%$imb" "$verdict"
    else
      printf "%-35s %15s\n" "$name" "Test yapılmadı"
    fi
  done

  echo ""
  for entry in "${SCENARIOS[@]}"; do
    key="${entry%%:*}"
    name="${entry##*:}"
    file="$SCRIPT_DIR/$key/01-load-distribution.txt"
    if [[ -f "$file" ]]; then
      echo "--- $name ---"
      grep -E "Pod sayısı|Toplam istek|Başarılı|Hata|Beklenen" "$file" 2>/dev/null || true
      echo ""
    fi
  done

  # ────────────────────────────────────────────────────────────────────
  echo "================================================================"
  echo "=== TEST 2: THROUGHPUT (RPS) ==="
  echo ""
  printf "%-35s %10s %10s %10s %10s\n" "Senaryo" "c=10" "c=25" "c=50" "c=100"
  printf "%-35s %10s %10s %10s %10s\n" "-------" "----" "----" "----" "-----"

  for entry in "${SCENARIOS[@]}"; do
    key="${entry%%:*}"
    name="${entry##*:}"
    file="$SCRIPT_DIR/$key/02-throughput.txt"
    if [[ -f "$file" ]]; then
      r10=$(grep "Concurrency 10:" "$file" 2>/dev/null | grep -o "RPS=[0-9.]*" | cut -d= -f2 || echo "N/A")
      r25=$(grep "Concurrency 25:" "$file" 2>/dev/null | grep -o "RPS=[0-9.]*" | cut -d= -f2 || echo "N/A")
      r50=$(grep "Concurrency 50:" "$file" 2>/dev/null | grep -o "RPS=[0-9.]*" | cut -d= -f2 || echo "N/A")
      r100=$(grep "Concurrency 100:" "$file" 2>/dev/null | grep -o "RPS=[0-9.]*" | cut -d= -f2 || echo "N/A")
      printf "%-35s %10s %10s %10s %10s\n" "$name" "$r10" "$r25" "$r50" "$r100"
    else
      printf "%-35s %10s\n" "$name" "Test yapılmadı"
    fi
  done

  echo ""
  echo "Latency P99 (c=50):"
  printf "%-35s %15s\n" "Senaryo" "P99"
  for entry in "${SCENARIOS[@]}"; do
    key="${entry%%:*}"
    name="${entry##*:}"
    file="$SCRIPT_DIR/$key/02-throughput.txt"
    if [[ -f "$file" ]]; then
      p99=$(grep "Concurrency 50:" "$file" 2>/dev/null | grep -o "P99=[^ ]*" | cut -d= -f2 || echo "N/A")
      printf "%-35s %15s\n" "$name" "$p99"
    fi
  done

  # ────────────────────────────────────────────────────────────────────
  echo ""
  echo "================================================================"
  echo "=== TEST 3: KAYNAK TÜKETİMİ ==="
  echo ""
  for entry in "${SCENARIOS[@]}"; do
    key="${entry%%:*}"
    name="${entry##*:}"
    file="$SCRIPT_DIR/$key/03-resource-usage.txt"
    if [[ -f "$file" ]]; then
      echo "--- $name ---"
      echo "BOŞ DURUM:"
      grep -A30 "BOŞ DURUM" "$file" 2>/dev/null | grep -E "cpu|memory|m$|Mi$|CPU|MEMORY" | head -10 || echo "(veri yok)"
      echo ""
    else
      echo "--- $name: Test yapılmadı ---"
    fi
  done

  echo ""
  echo "================================================================"
  echo "=== GENEL DEĞERLENDİRME ==="
  echo ""
  echo "Yük Dağılımı:"
  echo "  - Tüm Gateway implementasyonları round-robin load balancing yapar"
  echo "  - Fark: Cilium eBPF seviyesinde, Nginx/Envoy L7 seviyesinde"
  echo ""
  echo "Throughput:"
  echo "  - Cilium: eBPF datapath sayesinde düşük latency, yüksek RPS beklenir"
  echo "  - Envoy Gateway: Zengin L7 özellik seti, orta seviye overhead"
  echo "  - Nginx GWF: Olgun ve optimize Nginx çekirdeği"
  echo ""
  echo "Kaynak Tüketimi:"
  echo "  - Flannel: En hafif CNI, minimal overhead"
  echo "  - Calico: Orta, eBPF modu olmadan iptables kullanır"
  echo "  - Cilium: En fazla CNI overhead (eBPF map'leri) ama Gateway ayrı pod gerektirmez"
  echo ""
  echo "================================================================"
} | tee "$REPORT_FILE"

echo ""
echo "[✓] Karşılaştırma raporu kaydedildi: $REPORT_FILE"
