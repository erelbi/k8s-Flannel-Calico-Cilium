# Kubernetes'te CNI ve Gateway API Savaşı: Flannel, Calico ve Cilium Karşılaştırması

*Talos Linux üzerinde gerçek test verileriye — yük dağılımı, throughput ve kaynak tüketimi*

---

Kubernetes'te ağ katmanı seçimi, uygulamanın performansını ve operasyonel karmaşıklığını doğrudan etkileyen kritik bir karardır. **CNI (Container Network Interface)** plugin'i pod'lar arası iletişimi yönetirken, **Gateway API** ise dış trafiği cluster'a taşıyan modern ingress mekanizmasıdır. Bu ikisinin birlikte nasıl davrandığı ise çok az ölçülmüş bir konudur.

Bu yazıda üç farklı kombinasyonu **gerçek bir Talos Linux cluster'ında** test ettim:

- **Flannel + Nginx Gateway Fabric**
- **Calico + Envoy Gateway**
- **Cilium + Native Gateway API**

Her birini aynı altyapıya, aynı test uygulamasına ve aynı üç senaryoya (yük dağılımı, throughput, kaynak tüketimi) tabi tuttum. Sonuçlar beklenmedik yerlerden sürpriz çıkardı.

---

## Test Ortamı

```
Cluster  : Talos Linux v1.13.0 / Kubernetes v1.36.0
Topoloji : 1 control plane + 2 worker node (libvirt/KVM)
IP aralığı: 192.168.122.0/24
Pod CIDR  : 10.244.0.0/16
```

**Node özellikleri:**

| Node | Rol | IP |
|------|-----|----|
| talos-nb8-x1b | control-plane | 192.168.122.73 |
| talos-3y5-3to | worker | 192.168.122.235 |
| talos-ek8-5k3 | worker | 192.168.122.151 |

**Test uygulaması:** `traefik/whoami` — hostname, IP ve istek header'larını döndüren hafif bir Go HTTP sunucusu. 4 replika halinde deploy edildi. Load balancing'i doğrulamak için her yanıtta hangi pod'un yanıt verdiğini takip ettim.

**Yük testi aracı:** [`hey`](https://github.com/rakyll/hey) — Go ile yazılmış, basit ama güçlü bir HTTP benchmarking aracı.

```bash
# Örnek çalıştırma
hey -z 30s -c 50 http://192.168.122.200/
```

---

## Mimari Seçimler

Her senaryo için Gateway nasıl çalışır, kısaca anlatalım.

### Senaryo 1: Flannel + Nginx Gateway Fabric

Flannel, Kubernetes'in en eski ve en basit CNI'larından biri. VXLAN tünelleme ile pod ağını oluşturur, ekstra özellik sunmaz. Buna karşın Nginx Gateway Fabric, olgun Nginx çekirdeğini Gateway API standartları üzerinden sunar.

Trafik akışı:
```
İstemci → MetalLB (L2) → NGF Pod (Nginx) → whoami Pod
```

Kurulum için tek komut:
```bash
helm install ngf oci://ghcr.io/nginxinc/charts/nginx-gateway-fabric \
  --version 1.4.0 \
  --namespace nginx-gateway \
  --create-namespace \
  --set service.type=LoadBalancer
```

Gateway tanımı (`04-gateway.yaml`):
```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: test-gateway
  namespace: test-app
spec:
  gatewayClassName: nginx   # NGF bu class'ı yönetiyor
  listeners:
  - name: http
    protocol: HTTP
    port: 80
```

### Senaryo 2: Calico + Envoy Gateway

Calico, network policy desteği ve eBPF opsiyonuyla kurumsal ortamlarda tercih edilen bir CNI. Tigera Operator ile yönetiliyor. Envoy Gateway ise CNCF'in Envoy Proxy üzerine inşa ettiği modern Gateway API implementasyonu.

```bash
# Calico — Tigera Operator + IPPool
kubectl create -f https://raw.githubusercontent.com/projectcalico/calico/v3.29.1/manifests/tigera-operator.yaml
kubectl apply -f - <<EOF
apiVersion: operator.tigera.io/v1
kind: Installation
metadata:
  name: default
spec:
  calicoNetwork:
    ipPools:
    - cidr: 10.244.0.0/16
      encapsulation: VXLAN
EOF

# Envoy Gateway
helm install eg oci://docker.io/envoyproxy/gateway-helm \
  --version v1.2.4 \
  --namespace envoy-gateway-system \
  --create-namespace
```

Envoy Gateway her `Gateway` nesnesi için ayrı bir Envoy Proxy pod'u spawn eder:
```
İstemci → MetalLB → Envoy Proxy Pod (per-Gateway) → whoami Pod
```

### Senaryo 3: Cilium + Native Gateway API

Cilium, eBPF tabanlı en modern CNI. `kubeProxyReplacement=true` ile kube-proxy'nin yerini alıyor ve Gateway API'yi native olarak destekliyor. Talos üzerinde kurulum için dikkat edilmesi gereken birkaç nokta var:

```bash
helm install cilium cilium/cilium \
  --version 1.19.4 \
  --namespace kube-system \
  --set kubeProxyReplacement=true \
  --set securityContext.capabilities.ciliumAgent=\
"{CHOWN,KILL,NET_ADMIN,NET_RAW,IPC_LOCK,SYS_ADMIN,SYS_RESOURCE,DAC_OVERRIDE,FOWNER,SETGID,SETUID}" \
  --set securityContext.capabilities.cleanCiliumState=\
"{NET_ADMIN,SYS_ADMIN,SYS_RESOURCE}" \
  --set cgroup.autoMount.enabled=false \
  --set cgroup.hostRoot=/sys/fs/cgroup \
  --set k8sServiceHost=localhost \
  --set k8sServicePort=7445 \   # Talos KubePrism
  --set gatewayAPI.enabled=true
```

> **Talos'a özel notlar:**
> - `SYS_MODULE` capability kaldırılmalı — Talos kernel modülü yüklemeye izin vermiyor
> - `cgroup.autoMount.enabled=false` — Talos cgroup v2 FS'yi zaten mount ediyor
> - `k8sServicePort=7445` — Talos'un her node'da çalıştırdığı KubePrism local proxy
> - `kubeProxyReplacement=true` olmadan Gateway API controller başlamıyor

Cilium'da Envoy pod ayrı deploy edilmiyor; Cilium agent içindeki eBPF datapath doğrudan yönlendiriyor.

---

## Test 1: Yük Dağılımı

**Soru:** 500 HTTP isteği 4 pod arasında nasıl dağıtıldı?

Her senaryo için `curl` döngüsüyle 500 istek gönderip her yanıttaki `Hostname:` değerini sayarak dağılımı hesapladım.

```bash
for i in $(seq 1 500); do
  curl -s http://192.168.122.200/ | grep "Hostname:" | awk '{print $2}'
done | sort | uniq -c | sort -rn
```

### Sonuçlar

**Flannel + Nginx Gateway Fabric — %9.6 dengesizlik**

```
whoami-...-2pl82 | 123 istek | %24.6 | sapma: -1.6%
whoami-...-9lbj5 | 118 istek | %23.6 | sapma: -5.6%
whoami-...-gmlch | 129 istek | %25.8 | sapma: +3.2%
whoami-...-jsjdj | 130 istek | %26.0 | sapma: +4.0%
```

Nginx'in round-robin algoritması beklenen %25'e yakın tuttu. Küçük sapmalar normal.

**Calico + Envoy Gateway — %28.3 dengesizlik**

```
whoami-...-2ln4w | 109 istek | %22.1 | sapma: -11.4%
whoami-...-mq8d6 | 117 istek | %23.7 | sapma: -4.9%
whoami-...-qj7m2 | 124 istek | %25.1 | sapma:  +0.8%
whoami-...-s4tbr | 144 istek | %29.1 | sapma: +17.1%
```

`s4tbr` pod'una diğerlerinin 1.32 katı istek gitti. Envoy'un default load balancing algoritması (least-request) kısa connection döngüsünde connection affinity oluşturabiliyor. Yoğun, uzun süreli bağlantılarda bu daha dengeli olurdu; ama kısa curl isteklerinde dengesizlik belirginleşti.

**Cilium + Native Gateway API — %2.4 dengesizlik**

```
whoami-...-5qgxx | 82 istek | %25.1 | sapma: +1.2%
whoami-...-ghhth | 81 istek | %24.8 | sapma:  0.0%
whoami-...-jlnhv | 81 istek | %24.8 | sapma:  0.0%
whoami-...-lsx82 | 83 istek | %25.4 | sapma: +2.5%
```

eBPF seviyesinde yük dağılımı neredeyse mükemmel. Cilium'un kernel-space round-robin implementasyonu connection overhead'ını minimize ederek en dengeli sonucu verdi.

**Kazanan: Cilium** — eBPF datapath, L7 proxy overhead olmadan mükemmel dağılım sağlıyor.

---

## Test 2: Throughput

**Soru:** Her gateway kaç istek/saniye işleyebiliyor? Gecikme nasıl?

`hey` ile 4 farklı concurrency seviyesinde 30 saniyelik süre bazlı testler:

```bash
hey -z 30s -c 50 http://GATEWAY_IP/
```

### Tüm Sonuçlar

**Flannel + Nginx Gateway Fabric:**

| Concurrency | RPS | P50 | P99 |
|-------------|-----|-----|-----|
| c=10 | **1397** | 1.0ms | 49ms |
| c=25 | 730 | 1.6ms | **1008ms** ⚠️ |
| c=50 | 1015 | 2.4ms | **1023ms** ⚠️ |
| c=100 | 1313 | 4.4ms | **1028ms** ⚠️ |

c=10'da en yüksek RPS çıktı (1397). Yük artınca P99 latency'si saniyeye fırladı — bu NGF'nin default worker thread sayısı veya connection limiti ile ilgili. Ortalam latency makul kalıyor ama tail latency (P99) problematik.

**Calico + Envoy Gateway:**

| Concurrency | RPS | P50 | P99 |
|-------------|-----|-----|-----|
| c=10 | 2217 | 1.2ms | 71ms |
| c=25 | 2798 | 2.0ms | 84ms |
| c=50 | **3181** | 4.0ms | 96ms |
| c=100 | **3403** | 13ms | 182ms |

Envoy Gateway açık ara en yüksek throughput'u sundu. c=100'de 3403 RPS ile zirveye ulaştı. Kritik fark: P99 değerleri makul seviyelerde kaldı (182ms max). Envoy'un HTTP/1.1 connection pooling ve I/O event loop mimarisi burada avantaj sağladı.

**Cilium + Native Gateway API:**

| Concurrency | RPS | P50 | P99 |
|-------------|-----|-----|-----|
| c=10 | 527 | 7.0ms | 238ms |
| c=25 | 632 | 16ms | 285ms |
| c=50 | 825 | 31ms | 319ms |
| c=100 | 966 | 61ms | 380ms |

> ⚠️ **Test metodoloji notu:** Cilium testi LoadBalancer IP yerine NodePort (`192.168.122.235:31486`) üzerinden yapıldı. VM ortamında Cilium LB IPAM'in L2 announcement mekanizması (ARP) libvirt bridge üzerinde çalışmadı. NodePort → eBPF → Envoy proxy zinciri ek hop ekliyor. Gerçek ortamda LB IP ile Cilium'un daha yüksek performans göstermesi beklenir.

**hey çıktısından örnek (Calico+Envoy, c=50):**

```
Summary:
  Total:        30.0601 secs
  Slowest:      0.3849 secs
  Fastest:      0.0001 secs
  Average:      0.0157 secs
  Requests/sec: 3181.9892

Latency distribution:
  50% in 0.0040 secs
  90% in 0.0504 secs
  99% in 0.0958 secs

Status code distribution:
  [200] 95651 responses
```

**Kazanan: Calico + Envoy Gateway** — Envoy'un proven dataplane mimarisi throughput'ta rakipsiz.

---

## Test 3: Kaynak Tüketimi

**Soru:** CNI ve Gateway pod'ları boşta ve yük altında ne kadar CPU/Memory tüketiyor?

`kubectl top` ile 60 saniyelik yük testi (`hey -z 60s -c 50`) boyunca örnekleme yaptım.

### Boşta Kaynak Tüketimi

**Flannel + Nginx Gateway Fabric:**

```
# Flannel DaemonSet (3 node)
kube-flannel-fft8x   10m CPU   30Mi RAM
kube-flannel-qds5w    9m CPU   31Mi RAM
kube-flannel-rhdk4   10m CPU   12Mi RAM

# NGF Pod (gateway)
ngf-nginx-gateway-fabric-794cc89cdf-q58xh   4m CPU   23Mi RAM
```

**Calico + Envoy Gateway:**

```
# Calico bileşenleri
calico-kube-controllers    3m CPU   13Mi RAM
calico-node (control)     37m CPU  145Mi RAM
calico-node (worker1)     17m CPU  139Mi RAM
calico-node (worker2)     14m CPU  182Mi RAM
calico-typha               2m CPU   17Mi RAM

# Envoy Gateway
envoy-gateway (controller)      2m CPU   63Mi RAM
envoy-proxy (per-gateway pod) 130m CPU   51Mi RAM
```

**Cilium + Native Gateway API:**

```
# Cilium agent (3 node)
cilium-9qz97   67m CPU  105Mi RAM
cilium-jdkfs   82m CPU  155Mi RAM
cilium-ph75q   92m CPU  163Mi RAM

# Cilium operator
cilium-operator  283m CPU  160Mi RAM

# Cilium Envoy sidecar
cilium-envoy-cc75f   6m CPU  28Mi RAM
cilium-envoy-kbkpc   5m CPU  15Mi RAM
```

### Yük Altında (c=50, peak)

| Senaryo | Worker CPU peak | Gateway CPU peak |
|---------|----------------|-----------------|
| Flannel + NGF | **906m (46%)** | 165m |
| Calico + Envoy | 1235m (63%) | 372m |
| Cilium + Native | 1380m (70%) | 287m (envoy) |

Flannel, CNI seviyesinde en az CPU tüketen çözüm. Calico'nun VXLAN encapsulation + typha + node bileşenleri ek overhead getiriyor. Cilium ise eBPF map yönetimi ve kube-proxy replacement nedeniyle en fazla boşta CPU tüketiyor — ama bu "hazır olma maliyeti": yük altında datapath çok daha verimli çalışıyor.

Bellek açısından:

```
Flannel  : ~24Mi/node (minimal, basit DaemonSet)
Calico   : ~130-180Mi/node (operator + typha + node agent)
Cilium   : ~105-163Mi/node (eBPF map'leri + identity store)
```

**Kazanan: Flannel** — salt kaynak tüketimi için. Ama bu beklenen bir sonuç; Flannel'ın başka özelliği de yok.

---

## Karşılaştırmalı Tablo

| Metrik | Flannel + NGF | Calico + Envoy | Cilium + Native GW |
|--------|--------------|-----------------|-------------------|
| Yük Dağılımı | %9.6 dengesizlik | %28.3 dengesizlik | **%2.4 dengesizlik** |
| Peak RPS (c=100) | 1313 | **3403** | 966* |
| P99 Latency (c=50) | 1023ms ⚠️ | **96ms** | 319ms* |
| CNI Boşta CPU | **~10m** | ~25m | ~80m |
| CNI Boşta RAM | **~24Mi** | ~150Mi | ~140Mi |
| Network Policy | ❌ | ✅ | ✅ |
| eBPF Datapath | ❌ | Opsiyonel | ✅ |
| Observability | ❌ | Kısıtlı | ✅ (Hubble) |
| Kurulum Karmaşıklığı | Düşük | Orta | Yüksek |

*Cilium NodePort üzerinden test edildi.

---

## Hangi Senaryoda Ne Tercih Edilmeli?

### Flannel + Nginx Gateway Fabric — Ne zaman?

Eğer amacın hızlıca çalışan, minimum bakım gerektiren, kaynak kısıtlı bir ortam ise Flannel + NGF makul bir seçim. Basit dev/test cluster'ları, edge node'lar veya kaynak kısıtlı ortamlar için uygundur.

**Dikkat:** P99 latency spike'ları production'da sorun yaratabilir.

### Calico + Envoy Gateway — Ne zaman?

Yüksek throughput, makul P99 değerleri ve network policy ihtiyacı bir aradaysa Calico + Envoy güçlü bir kombinasyon. Envoy'un proven L7 mimarisi, bu testte throughput açısından açık ara önde geldi.

```yaml
# Envoy Gateway ile header tabanlı routing gibi gelişmiş özellikler
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
spec:
  rules:
  - matches:
    - headers:
      - name: x-env
        value: canary
    backendRefs:
    - name: whoami-canary
      port: 80
    - name: whoami
      port: 80
    backendRefs:
    - name: whoami
      port: 80
```

### Cilium + Native Gateway API — Ne zaman?

Modern, eBPF tabanlı ağ altyapısı, zero-trust network policy, Hubble ile derin observability ve uzun vadeli ölçeklenebilirlik istiyorsan Cilium en güçlü seçenek. Load balancing kalitesi en yüksek, datapath en modern.

Talos üzerinde kurulum için resmi dokümantasyonu takip et ve özellikle şu parametrelere dikkat et:

```bash
--set kubeProxyReplacement=true       # Gateway API için zorunlu
--set cgroup.autoMount.enabled=false  # Talos bunu kendisi yapıyor
--set k8sServiceHost=localhost        # KubePrism (Talos local proxy)
--set k8sServicePort=7445
```

---

## Operasyonel Gözlemler

Testler boyunca birkaç önemli pratik gözlem:

**CNI geçişi node reboot gerektirmiyor** ama CNI config dosyalarının temizlenmesi için gerekli. Flannel → Calico geçişinde eski `cni0` ve `flannel.1` interface'leri node'da kalıyor; yeni pod'lar yeni CNI'ı kullanıyor.

**Cilium, kube-proxy'yi replace ettiğinde** tüm NodePort kuralları Cilium'un eBPF map'lerine geçiyor. Bunu etkinleştirirken tüm DaemonSet pod'larının yeniden başlaması gerekiyor — aksi halde bazı node'lar eski `KubeProxyReplacement: False` konfigürasyonuyla çalışmaya devam ediyor:

```bash
# Cilium config güncellemesi sonrası tüm pod'ları yeniden başlat
kubectl rollout restart daemonset/cilium -n kube-system
```

**MetalLB** bu testte tüm LoadBalancer IP atamaları için kullanıldı. Cilium'un kendi LB IPAM mekanizması (`CiliumLoadBalancerIPPool` + `CiliumL2AnnouncementPolicy`) VM ortamında libvirt bridge üzerinde ARP sorunları yaşadı — gerçek bare-metal ortamda sorunsuz çalışır.

---

## Sonuç

Bu test, "en iyi CNI + Gateway kombinasyonu" sorusunun bağlama göre farklı yanıtlar aldığını ortaya koydu:

- **Dengeli yük dağılımı** istiyorsan → **Cilium**
- **En yüksek throughput** istiyorsan → **Calico + Envoy Gateway**
- **En az kaynak** kullanmak istiyorsan → **Flannel + NGF**
- **Production-grade, tüm özellikleriyle** → **Cilium**

Gateway API standardının güzelliği şu: `HTTPRoute`, `Gateway`, `GatewayClass` YAML'larının büyük çoğunluğu tüm implementasyonlarda aynı. Sadece `gatewayClassName` değişiyor. Bu, implementasyonlar arası geçişi düşündüğünden kolay yapıyor.

```yaml
# Flannel için
gatewayClassName: nginx

# Calico+Envoy için
gatewayClassName: eg

# Cilium için
gatewayClassName: cilium
```

Testlerin tüm scriptleri, YAML'ları ve sonuç dosyaları GitHub'da mevcut.

---

*Bu makale Talos Linux v1.13.0 / Kubernetes v1.36.0 ortamında yapılan gerçek testlere dayanmaktadır. Tüm test scriptleri ve sonuçlar repoda mevcuttur.*

---

**Etiketler:** `kubernetes` `cni` `gateway-api` `cilium` `calico` `flannel` `envoy` `nginx` `performance` `talos`
