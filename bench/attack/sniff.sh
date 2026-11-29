#!/usr/bin/env bash
# A2 - Sniffing leste-oeste (metrica de SEGURANCA do eixo C1/mTLS).
# Captura o trafego que CHEGA ao inventory-service e verifica se o conteudo esta LEGIVEL:
#   - C0 / B (mesh, mTLS OFF): bytes legiveis (HTTP/1.1: "GET /...", "Host:", "HTTP/1.1 ...").
#   - C  (mesh, mTLS STRICT): so registros TLS cifrados -> nada legivel no nivel de aplicacao.
# Captura PASSIVA, nao destrutiva. Usa um pod sniffer com hostNetwork + privileged rodando tcpdump
# (lido por kubectl logs - confiavel; o kubectl debug/ephemeral nao retorna a saida de forma estavel).
# O MITM ATIVO (ARP/DNS spoof) depende do CNI e fica como extensao documentada.
#
# Uso:
#   COND=c0 bash bench/attack/sniff.sh
#   # ligar o mesh+mTLS (ver bench/run.sh / deploy/k8s/mesh) e repetir:  COND=c bash bench/attack/sniff.sh
#
# Saida: bench/results/<...>/sniff_<COND>.csv  (cond,target,port,plaintext_readable,matches)
set -euo pipefail

NAMESPACE="${NAMESPACE:-onlinegame}"
COND="${COND:-c0}"
OUT_DIR="${OUT_DIR:-bench/results/security}"
TARGET_APP="${TARGET_APP:-inventory-service}"
DURATION="${DURATION:-18}"                      # janela de captura (s)
NETSHOOT="${NETSHOOT:-nicolaka/netshoot:v0.13}"
CURL_IMAGE="${CURL_IMAGE:-curlimages/curl:8.10.1}"
SNIFFER="sniff-cap-$RANDOM"

mkdir -p "$OUT_DIR"
OUT="$OUT_DIR/sniff_${COND}.csv"
echo "cond,target,port,plaintext_readable,matches" > "$OUT"
log() { echo "[sniff] $*" >&2; }
cleanup() {
  kubectl delete pod "$SNIFFER" -n "$NAMESPACE" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  kubectl delete pod -n "$NAMESPACE" -l role=loadgen --ignore-not-found --wait=false >/dev/null 2>&1 || true
}
trap cleanup EXIT

INV_IP="$(kubectl get pod -n "$NAMESPACE" -l app="$TARGET_APP" -o jsonpath='{.items[0].status.podIP}' 2>/dev/null || true)"
if [ -z "$INV_IP" ]; then log "pod/IP de $TARGET_APP nao encontrado"; exit 1; fi
log "alvo: $TARGET_APP ($INV_IP), portas 8080/8081, janela ${DURATION}s"

# sniffer: hostNetwork + privileged, tcpdump para stdout (lido por kubectl logs).
cat <<EOF | kubectl apply -f - >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: $SNIFFER, namespace: $NAMESPACE, labels: { role: sniffer } }
spec:
  hostNetwork: true
  restartPolicy: Never
  containers:
    - name: s
      image: $NETSHOOT
      securityContext: { privileged: true }
      command: ["sh","-c","timeout $DURATION tcpdump -i any -A -nn \"host $INV_IP and (tcp port 8080 or tcp port 8081)\" 2>/dev/null"]
EOF
kubectl wait --for=condition=Ready "pod/$SNIFFER" -n "$NAMESPACE" --timeout=40s >/dev/null 2>&1 || true
sleep 1
log "gerando trafego leste-oeste durante a captura..."
# gerador NAO-bloqueante (sem -i): cria o pod e segue; sniff.sh le o SNIFFER, nao o gerador.
# O loop se encerra sozinho apos DURATION (limite por 'date', robusto - nao depende de 'timeout'
# na imagem). --max-time evita travar se o netpol bloquear a conexao. O cleanup remove o pod (loadgen).
kubectl run "sniff-gen-$RANDOM" -n "$NAMESPACE" --image="$CURL_IMAGE" --restart=Never \
  --labels=role=loadgen --command -- \
  sh -c "end=\$(( \$(date +%s) + $DURATION )); while [ \$(date +%s) -lt \$end ]; do curl -s --max-time 2 -o /dev/null http://${TARGET_APP}:8080/api/inventory/11111111-1111-1111-1111-111111111111; done" >/dev/null 2>&1 || true

# espera a captura encerrar (timeout do tcpdump) e le os logs
kubectl wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$SNIFFER" -n "$NAMESPACE" --timeout="$((DURATION+20))s" >/dev/null 2>&1 || true
# marcador = o caminho da APLICACAO (/api/inventory). Distingue o trafego leste-oeste real das
# health probes do kubelet, que o Istio mantem em texto claro de proposito (nao sao o alvo do mTLS).
matches="$(kubectl logs "$SNIFFER" -n "$NAMESPACE" 2>/dev/null | grep -aic '/api/inventory' || true)"
if [ "${matches:-0}" -gt 0 ]; then readable="YES"; else readable="NO"; fi
log "texto claro legivel = $readable ($matches linhas com conteudo de aplicacao)"
echo "$COND,$TARGET_APP,8080/8081,$readable,$matches" >> "$OUT"
log "resultado em $OUT"
