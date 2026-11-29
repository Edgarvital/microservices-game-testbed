#!/usr/bin/env bash
# A2 - Sniffing leste-oeste (metrica de SEGURANCA do eixo C1/mTLS).
# Captura o trafego que CHEGA ao inventory-service (eth0 do pod, via ephemeral container que
# compartilha o netns) e verifica se o conteudo esta LEGIVEL em texto claro:
#   - C0 / B (mesh, mTLS OFF): bytes legiveis (HTTP/2, headers gRPC, ":path", "application/grpc").
#   - C  (mesh, mTLS STRICT): so registros TLS cifrados -> nada legivel no nivel de aplicacao.
# Captura PASSIVA, nao destrutiva. O MITM ATIVO (ARP/DNS spoof) depende do CNI e fica como
# extensao documentada; aqui medimos a confidencialidade (texto claro S/N), que e o alvo do mTLS.
#
# Uso:
#   COND=c0 bash bench/attack/sniff.sh
#   # ligar o mesh+mTLS (ver bench/run.sh / deploy/k8s/mesh) e repetir:
#   COND=c  bash bench/attack/sniff.sh
#
# Saida: bench/results/<...>/sniff_<COND>.csv  (cond,target,port,plaintext_readable,matches)
set -euo pipefail

NAMESPACE="${NAMESPACE:-onlinegame}"
COND="${COND:-c0}"
OUT_DIR="${OUT_DIR:-bench/results/security}"
TARGET_APP="${TARGET_APP:-inventory-service}"
PORTS="${PORTS:-8080 or tcp port 8081}"      # REST + gRPC do inventory
DURATION="${DURATION:-8}"                      # janela de captura (s)
NETSHOOT="${NETSHOOT:-nicolaka/netshoot:v0.13}"
CURL_IMAGE="${CURL_IMAGE:-curlimages/curl:8.10.1}"

mkdir -p "$OUT_DIR"
OUT="$OUT_DIR/sniff_${COND}.csv"
echo "cond,target,port,plaintext_readable,matches" > "$OUT"
log() { echo "[sniff] $*" >&2; }

POD="$(kubectl get pod -n "$NAMESPACE" -l app="$TARGET_APP" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
if [ -z "$POD" ]; then log "pod de $TARGET_APP nao encontrado no namespace $NAMESPACE"; exit 1; fi
log "alvo: pod $POD ($TARGET_APP), portas [$PORTS], janela ${DURATION}s"

CAP="$(mktemp)"; trap 'rm -f "$CAP"' EXIT

# tcpdump por DURATION s no netns do pod; procura marcadores de texto claro de HTTP/2 e gRPC.
log "iniciando captura (ephemeral container no pod)..."
kubectl debug -q -i "$POD" -n "$NAMESPACE" --image="$NETSHOOT" --target="$TARGET_APP" -- \
  sh -c "timeout ${DURATION} tcpdump -i eth0 -A -l 'tcp port ${PORTS}' 2>/dev/null \
         | grep -aiE ':path|:method|application/grpc|content-type|HTTP/' || true" > "$CAP" 2>/dev/null &
SNIFF_PID=$!

sleep 2
# gera trafego leste-oeste durante a captura (mesmo 401 expoe headers cleartext em C0).
log "gerando trafego para o inventory durante a captura..."
for i in 1 2 3 4 5; do
  kubectl run "sniff-gen-$RANDOM" -n "$NAMESPACE" --image="$CURL_IMAGE" --restart=Never -i --rm -q \
    --labels=role=loadgen -- \
    curl -s -o /dev/null "http://${TARGET_APP}:8080/api/inventory/11111111-1111-1111-1111-111111111111" >/dev/null 2>&1 || true
done

wait "$SNIFF_PID" 2>/dev/null || true
matches="$(wc -l < "$CAP" | tr -d ' ')"
if [ "${matches:-0}" -gt 0 ]; then readable="YES"; else readable="NO"; fi
log "texto claro legivel = $readable ($matches linhas com marcadores de aplicacao)"
echo "$COND,$TARGET_APP,8080/8081,$readable,$matches" >> "$OUT"
log "resultado em $OUT"
