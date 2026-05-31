#!/bin/bash
# Metrics-server kur (kubectl top için gerekli)
# Talos'ta kubelet TLS doğrulaması yapılmaz, bu yüzden --kubelet-insecure-tls eklenir
set -euo pipefail

export KUBECONFIG="${KUBECONFIG:-$(cd "$(dirname "$0")/.." && pwd)/kubeconfig-talos-ev-test.yaml}"

echo "[+] Metrics-server kuruluyor..."
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

echo "[+] Talos için kubelet-insecure-tls yaması uygulanıyor..."
kubectl patch deployment metrics-server -n kube-system --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'

echo "[+] Metrics-server hazır olması bekleniyor..."
kubectl rollout status deployment/metrics-server -n kube-system --timeout=180s

echo "[✓] Metrics-server hazır"
kubectl top nodes
