# Kubernetes CNI + Gateway API Karşılaştırma Testleri

**Küme:** Talos v1.13.0 / Kubernetes v1.36.0  
**Topoloji:** 1 control plane + 2 worker node (libvirt/KVM, 192.168.122.x)  
**Test Uygulaması:** `traefik/whoami` (4 replika, hostname döndürür)

## Test Senaryoları

| # | CNI | Gateway | Dizin |
|---|-----|---------|-------|
| 1 | Flannel (mevcut) | Nginx Gateway Fabric | `01-flannel-nginx-gateway/` |
| 2 | Calico | Envoy Gateway | `02-calico-envoy-gateway/` |
| 3 | Cilium | Native Gateway API | `03-cilium-gateway-api/` |

## Test Metrikleri

1. **Yük Dağılımı** — 500 istek, pod başına düşen istek sayısı ve dengesizlik oranı
2. **Throughput** — 30s süre bazlı test, 4 farklı eşzamanlılık seviyesi (c=10/25/50/100), RPS + P50/P99
3. **Kaynak Tüketimi** — Boşta ve 60s yük altında CNI + Gateway pod CPU/Memory

## Hızlı Başlangıç

```bash
export KUBECONFIG=/home/ebilsel/k8s-cni-test/kubeconfig-talos-ev-test.yaml

# 1. Araçları kur (helm, hey, metrics-server)
bash 00-prerequisites/install-tools.sh
bash 00-prerequisites/install-metrics-server.sh

# 2. Test 1: Flannel + Nginx Gateway Fabric (Flannel zaten kurulu)
bash 01-flannel-nginx-gateway/install/02-install-nginx-gateway-fabric.sh
kubectl apply -f 01-flannel-nginx-gateway/app/
kubectl wait deployment whoami -n test-app --for=condition=Available --timeout=120s
bash 01-flannel-nginx-gateway/tests/run-all-tests.sh

# 3. Test 2: Calico + Envoy Gateway
bash 02-calico-envoy-gateway/install/00-remove-previous.sh   # Flannel kaldır + node reboot
bash 02-calico-envoy-gateway/install/01-install-calico.sh
bash 02-calico-envoy-gateway/install/02-install-envoy-gateway.sh
kubectl apply -f 02-calico-envoy-gateway/app/
kubectl wait deployment whoami -n test-app --for=condition=Available --timeout=120s
bash 02-calico-envoy-gateway/tests/run-all-tests.sh

# 4. Test 3: Cilium + Native Gateway API
bash 03-cilium-gateway-api/install/00-remove-previous.sh     # Calico kaldır + node reboot
bash 03-cilium-gateway-api/install/01-install-cilium.sh
kubectl apply -f 03-cilium-gateway-api/app/
kubectl wait deployment whoami -n test-app --for=condition=Available --timeout=120s
bash 03-cilium-gateway-api/tests/run-all-tests.sh

# 5. Karşılaştırma raporu
bash results/compare-results.sh
```

## Dikkat Edilmesi Gerekenler

### CNI Geçişi (Önemli!)
- Flannel → Calico ve Calico → Cilium geçişi **node reboot** gerektirir
- `00-remove-previous.sh` scriptleri `talosctl reboot` çalıştırır
- Worker node'ların yeniden başlaması 2-3 dakika sürer
- Control plane node'unu reboot etmeye **gerek yok**

### MetalLB / LoadBalancer
- Senaryo 1-2: MetalLB (192.168.122.200-220 arası IP havuzu)
- Senaryo 3: Cilium kendi L2 IP atama mekanizmasını kullanır (CiliumLoadBalancerIPPool)

### metrics-server
- `kubectl top` için gerekli
- Talos'ta `--kubelet-insecure-tls` flag'i zorunlu

### Cilium + K8s 1.36
- Cilium 1.17+ gerektirir
- `01-install-cilium.sh` GitHub API'den güncel sürümü otomatik tespit eder

## Dizin Yapısı

```
k8s-cni-test/
├── kubeconfig-talos-ev-test.yaml
├── 00-prerequisites/
│   ├── install-tools.sh          # helm + hey kur
│   ├── install-metrics-server.sh # kubectl top için
│   ├── install-metallb.sh        # MetalLB kur
│   └── metallb-config.yaml       # IP havuzu: 192.168.122.200-220
├── 01-flannel-nginx-gateway/
│   ├── install/                  # Nginx GWF kurulum scriptleri
│   ├── app/                      # K8s manifest'leri (Gateway, HTTPRoute, Deployment)
│   └── tests/                    # Test scriptleri
├── 02-calico-envoy-gateway/
│   ├── install/                  # Calico + Envoy GW kurulum scriptleri
│   ├── app/
│   └── tests/
├── 03-cilium-gateway-api/
│   ├── install/                  # Cilium kurulum scriptleri
│   ├── app/
│   └── tests/
└── results/
    ├── flannel-nginx/            # Test 1 sonuçları
    ├── calico-envoy/             # Test 2 sonuçları
    ├── cilium-gateway/           # Test 3 sonuçları
    └── compare-results.sh        # Karşılaştırma raporu
```
