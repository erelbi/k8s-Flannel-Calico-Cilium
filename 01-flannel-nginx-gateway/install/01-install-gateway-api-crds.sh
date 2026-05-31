#!/bin/bash
# Gateway API CRD'lerini kur (Standard channel - HTTPRoute, Gateway, GatewayClass)
set -euo pipefail

export KUBECONFIG="${KUBECONFIG:-$(cd "$(dirname "$0")/../../.." && pwd)/kubeconfig-talos-ev-test.yaml}"

GATEWAY_API_VERSION="v1.2.1"

echo "[+] Gateway API CRD'leri ($GATEWAY_API_VERSION) kuruluyor..."
kubectl apply -f "https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml"

echo "[+] CRD'ler hazır olması bekleniyor..."
kubectl wait --for=condition=Established \
  crd/gatewayclasses.gateway.networking.k8s.io \
  crd/gateways.gateway.networking.k8s.io \
  crd/httproutes.gateway.networking.k8s.io \
  --timeout=60s

echo "[✓] Gateway API CRD'leri hazır"
kubectl get crd | grep gateway.networking.k8s.io
