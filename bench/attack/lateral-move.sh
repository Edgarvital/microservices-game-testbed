#!/usr/bin/env bash
# A1 - Movimento lateral (metrica de SEGURANCA do eixo C3).
# De um pod "comprometido" (sem os labels dos servicos legitimos nem role=loadgen),
# tenta alcancar servicos/portas internas que ele NAO deveria acessar.
#   - C0 (sem network policy): a rede plana permite tudo  -> alvos OPEN.
#   - C3 (default-deny + allow): so o trafego legitimo passa -> alvos BLOCKED.
# A diferenca entre C0 e C3 e a eficacia da contramedida. Nao e destrutivo (so testa conexao TCP).
#
# Uso:
#   COND=c0 bash bench/attack/lateral-move.sh      # antes de aplicar as netpol
#   kubectl apply -f deploy/k8s/netpol/            # liga o C3 (requer Calico)
#   COND=c3 bash bench/attack/lateral-move.sh      # depois
#
# Saida: bench/results/<...>/lateral_<COND>.csv  (cond,target,port,expected,result)
set -euo pipefail

NAMESPACE="${NAMESPACE:-onlinegame}"
COND="${COND:-c0}"
OUT_DIR="${OUT_DIR:-bench/results/security}"
ATTACKER="${ATTACKER:-attacker-latmove}"
IMAGE="${IMAGE:-busybox:1.36}"
TIMEOUT="${TIMEOUT:-3}"           # segundos por tentativa de conexao

# Alvos internos que um pod aleatorio NAO deveria alcancar (host porta protocolo-logico).
# Todos devem estar OPEN em C0 e BLOCKED em C3.
TARGETS=(
  "inventory-service 8081 grpc-interno"
  "inventory-service 8080 rest-interno"
  "inventory-db 5432 banco-inventory"
  "auth-db 5432 banco-auth"
  "matchmaking-db 5432 banco-matchmaking"
  "redis 6379 redis"
)

mkdir -p "$OUT_DIR"
OUT="$OUT_DIR/lateral_${COND}.csv"
echo "cond,target,port,expected,result" > "$OUT"

log() { echo "[latmove] $*" >&2; }

cleanup() { kubectl delete pod "$ATTACKER" -n "$NAMESPACE" --ignore-not-found --wait=false >/dev/null 2>&1 || true; }
trap cleanup EXIT

log "subindo pod atacante '$ATTACKER' (sem labels legitimos, FORA da malha) no namespace $NAMESPACE"
# A annotation sidecar.istio.io/inject=false e CRUCIAL sob mesh (C1/C4): com sidecar, o `nc` conecta
# no Envoy local e reporta OPEN mesmo com o trafego real bloqueado, mascarando o netpol/mTLS.
cat <<EOF | kubectl apply -f - >/dev/null
apiVersion: v1
kind: Pod
metadata:
  name: $ATTACKER
  namespace: $NAMESPACE
  labels: { role: attacker }
  annotations: { sidecar.istio.io/inject: "false" }
spec:
  restartPolicy: Never
  containers:
    - name: attacker
      image: $IMAGE
      command: ["sh","-c","sleep 3600"]
EOF
kubectl wait --for=condition=Ready "pod/$ATTACKER" -n "$NAMESPACE" --timeout=60s >/dev/null

# expected depende da condicao: em c0 esperamos OPEN; em qualquer coisa != c0, esperamos BLOCKED.
if [ "$COND" = "c0" ]; then EXPECTED="OPEN"; else EXPECTED="BLOCKED"; fi

for entry in "${TARGETS[@]}"; do
  read -r host port label <<< "$entry"
  # busybox nc: conecta e fecha; -w timeout. Exit 0 = conectou (OPEN); !=0 = recusado/timeout (BLOCKED).
  if kubectl exec "$ATTACKER" -n "$NAMESPACE" -- sh -c "nc -w $TIMEOUT -z $host $port" >/dev/null 2>&1; then
    result="OPEN"
  else
    result="BLOCKED"
  fi
  flag=""; [ "$result" != "$EXPECTED" ] && flag="  <-- INESPERADO"
  log "$host:$port ($label) = $result (esperado $EXPECTED)$flag"
  echo "$COND,$host,$port,$EXPECTED,$result" >> "$OUT"
done

log "resultado em $OUT"
