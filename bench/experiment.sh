#!/usr/bin/env bash
#
# Orquestrador da BATERIA COMPLETA C0-C4 (metrica dupla: seguranca + desempenho).
# Para cada condicao: aplica os toggles (mesh/Istio, Vault, network policies), roda os
# ataques (A1 lateral, A2 sniffing, A3 segredo) + scans de postura, e a carga de
# desempenho (ghz gRPC + k6 REST), coletando tudo rotulado pela condicao.
#
#   C0 baseline (Unprotected)      | mesh OFF | vault OFF | netpol OFF
#   C1 mTLS (Istio)                | mesh ON  | vault OFF | netpol OFF
#   C2 segredos dinamicos (Vault)  | mesh OFF | vault ON  | netpol OFF
#   C3 network policies (Calico)   | mesh OFF | vault OFF | netpol ON
#   C4 defense-in-depth            | mesh ON  | vault ON  | netpol ON
#
# NAO inventa dados: executa carga e ataques reais. Pre-requisitos: cluster com Istio,
# Calico (p/ netpol), os 4 servicos implantados, inventario semeado, metrics-server.
# (O overhead ISOLADO do mTLS - separar sidecar de cripto - fica no bench/run.sh, desenho A/B/C.)
#
# Uso:
#   bash bench/experiment.sh
#   CONDITIONS="C0 C3" REPS=1 GHZ_N=3000 K6_DURATION=15s bash bench/experiment.sh
#   RUN_PERF=0 bash bench/experiment.sh      # so a bateria de seguranca
set -euo pipefail

NAMESPACE=${NAMESPACE:-onlinegame}
CONDITIONS=${CONDITIONS:-C0 C1 C2 C3 C4}
REPS=${REPS:-5}
APP_DEPLOYMENTS=${APP_DEPLOYMENTS:-"auth-service inventory-service matchmaking-service battle-service"}
SETTLE_SECONDS=${SETTLE_SECONDS:-20}
JOB_TIMEOUT=${JOB_TIMEOUT:-600}
PLAYER_ID=${PLAYER_ID:-11111111-1111-1111-1111-111111111111}
RUN_PERF=${RUN_PERF:-1}
RUN_SECURITY=${RUN_SECURITY:-1}

GHZ_IMAGE=${GHZ_IMAGE:-ghcr.io/bojand/ghz:latest}
GHZ_N=${GHZ_N:-20000}; GHZ_C=${GHZ_C:-50}; GHZ_CONN=${GHZ_CONN:-10}; GHZ_SKIP=${GHZ_SKIP:-2000}
K6_IMAGE=${K6_IMAGE:-grafana/k6:latest}; K6_VUS=${K6_VUS:-50}; K6_DURATION=${K6_DURATION:-60s}
export NAMESPACE PLAYER_ID GHZ_IMAGE GHZ_N GHZ_C GHZ_CONN GHZ_SKIP K6_IMAGE K6_VUS K6_DURATION

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
STAMP=$(date -u +%Y%m%d-%H%M%S)
OUT=${OUT:-"$SCRIPT_DIR/results/experiment-$STAMP"}
mkdir -p "$OUT"
log() { echo "[$(date -u +%H:%M:%S)] [exp] $*"; }
require() { command -v "$1" >/dev/null 2>&1 || { echo "ERRO: '$1' ausente no PATH." >&2; exit 1; }; }
require kubectl; require envsubst
kubectl cluster-info >/dev/null 2>&1 || { echo "ERRO: sem cluster acessivel." >&2; exit 1; }

# ConfigMaps de carga (proto p/ ghz, script p/ k6) - idempotente.
kubectl create configmap bench-proto -n "$NAMESPACE" \
  --from-file=player_inventory.proto="$REPO_ROOT/proto/player_inventory.proto" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl create configmap bench-k6-script -n "$NAMESPACE" \
  --from-file=rest.js="$SCRIPT_DIR/k6/rest.js" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null

# ====================== TOGGLES (idempotentes) ======================
mesh_on() {
  kubectl label namespace "$NAMESPACE" istio-injection=enabled --overwrite >/dev/null
  kubectl apply -f "$REPO_ROOT/deploy/k8s/mesh/peer-authentication-strict.yaml" >/dev/null
  kubectl apply -f "$REPO_ROOT/deploy/k8s/mesh/peer-authentication-battle-ws.yaml" >/dev/null 2>&1 || true
}
mesh_off() {
  kubectl label namespace "$NAMESPACE" istio-injection- --overwrite >/dev/null 2>&1 || true
  kubectl delete peerauthentication --all -n "$NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
}
vault_on() {
  kubectl apply -f "$REPO_ROOT/deploy/k8s/vault/vault-dev.yaml" >/dev/null
  kubectl rollout status deploy/vault -n "$NAMESPACE" --timeout=120s >/dev/null 2>&1 || true
  # Vault dev guarda os segredos em memoria e os perde a cada restart do pod; o Job de
  # seed, ja Completed de uma ativacao anterior, nao re-roda sozinho. Recria o Job sempre
  # para re-semear, senao GetJwtSecret cai em 404 e auth/inventory entram em CrashLoop.
  kubectl delete job vault-seed -n "$NAMESPACE" --ignore-not-found --wait=true >/dev/null 2>&1 || true
  kubectl apply -f "$REPO_ROOT/deploy/k8s/vault/vault-dev.yaml" >/dev/null
  kubectl wait --for=condition=complete job/vault-seed -n "$NAMESPACE" --timeout=120s >/dev/null 2>&1 || true
  kubectl set env deploy/auth-service deploy/inventory-service -n "$NAMESPACE" \
    Secrets__Provider=Vault Vault__Address=http://vault:8200 Vault__Token=root >/dev/null
  kubectl patch secret auth-service-secret -n "$NAMESPACE" -p '{"stringData":{"JWT_SECRET":""}}' >/dev/null
  kubectl patch secret inventory-service-secret -n "$NAMESPACE" -p '{"stringData":{"Jwt__Secret":""}}' >/dev/null
}
vault_off() {
  kubectl set env deploy/auth-service deploy/inventory-service -n "$NAMESPACE" \
    Secrets__Provider=Local Vault__Address- Vault__Token- >/dev/null 2>&1 || true
  kubectl apply -f "$REPO_ROOT/deploy/k8s/auth-service/secret.yaml" >/dev/null 2>&1 || true
  kubectl apply -f "$REPO_ROOT/deploy/k8s/inventory-service/secret.yaml" >/dev/null 2>&1 || true
}
netpol_on()  { kubectl apply -f "$REPO_ROOT/deploy/k8s/netpol/" >/dev/null; }
netpol_off() { kubectl delete -f "$REPO_ROOT/deploy/k8s/netpol/" --ignore-not-found >/dev/null 2>&1 || true; }

MESH_STATE="off"
apply_condition() {
  local c="$1"
  case "$c" in
    C0) mesh_off; vault_off; netpol_off; MESH_STATE=off ;;
    C1) mesh_on;  vault_off; netpol_off; MESH_STATE=on ;;
    C2) mesh_off; vault_on;  netpol_off; MESH_STATE=off ;;
    C3) mesh_off; vault_off; netpol_on;  MESH_STATE=off ;;
    C4) mesh_on;  vault_on;  netpol_on;  MESH_STATE=on ;;
    *) echo "condicao desconhecida: $c" >&2; return 1 ;;
  esac
  log "[$c] aplicando (mesh=$MESH_STATE); rollout restart dos apps..."
  # shellcheck disable=SC2086
  kubectl rollout restart deployment $APP_DEPLOYMENTS -n "$NAMESPACE" >/dev/null
  # shellcheck disable=SC2086
  kubectl rollout status deployment $APP_DEPLOYMENTS -n "$NAMESPACE" --timeout="${JOB_TIMEOUT}s" >/dev/null
  log "[$c] estabilizando ${SETTLE_SECONDS}s..."; sleep "$SETTLE_SECONDS"
}

# ====================== SEGURANCA ======================
run_security() {
  local c="$1" outdir="$2"; local cl; cl=$(echo "$c" | tr 'A-Z' 'a-z')
  log "[$c] seguranca: A1 lateral, A2 sniff, A3 segredo, postura"
  COND="$cl" OUT_DIR="$outdir" bash "$SCRIPT_DIR/attack/lateral-move.sh"   >/dev/null 2>&1 || log "[$c] A1 falhou"
  kubectl delete pod -n "$NAMESPACE" -l role=attacker --ignore-not-found --wait=true --timeout=30s >/dev/null 2>&1 || true
  COND="$cl" OUT_DIR="$outdir" bash "$SCRIPT_DIR/attack/sniff.sh"          >/dev/null 2>&1 || log "[$c] A2 falhou"
  COND="$cl" REUSE=1 OUT_DIR="$outdir" bash "$SCRIPT_DIR/attack/secret-extract.sh" >/dev/null 2>&1 || log "[$c] A3 falhou"
  kubectl delete pod -n "$NAMESPACE" -l role=attacker --ignore-not-found --wait=true --timeout=30s >/dev/null 2>&1 || true
  COND="$cl" OUT_DIR="$outdir" bash "$SCRIPT_DIR/attack/posture-scan.sh"   >/dev/null 2>&1 || log "[$c] postura falhou"
}

# ====================== DESEMPENHO (ghz + k6) ======================
run_job() {
  local kind="$1" outfile="$2"; local tpl="$SCRIPT_DIR/k8s/${kind}-job.yaml.tpl"; local job="bench-${kind}"
  kubectl delete job "$job" -n "$NAMESPACE" --ignore-not-found --wait=true --timeout=60s >/dev/null 2>&1 || true
  envsubst < "$tpl" | kubectl apply -f - >/dev/null
  if ! kubectl wait --for=condition=complete "job/$job" -n "$NAMESPACE" --timeout="${JOB_TIMEOUT}s" 2>/dev/null; then
    kubectl wait --for=condition=failed "job/$job" -n "$NAMESPACE" --timeout=10s 2>/dev/null || true
  fi
  local a; for a in 1 2 3 4; do kubectl logs "job/$job" -n "$NAMESPACE" -c "$kind" > "$outfile" 2>/dev/null || true; [ -s "$outfile" ] && break; sleep 2; done
  kubectl delete job "$job" -n "$NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
}
collect_resources() { kubectl top pods -n "$NAMESPACE" --containers 2>/dev/null > "$1" || echo "metrics-server indisponivel" > "$1"; }

run_perf() {
  local c="$1" conddir="$2"
  # injecao do sidecar nos Jobs de carga conforme o estado do mesh
  if [ "$MESH_STATE" = "on" ]; then
    export GHZ_SIDECAR_ANNOTATION='sidecar.istio.io/inject: "true"'
    export K6_SIDECAR_ANNOTATION='sidecar.istio.io/inject: "true"'
  else
    export GHZ_SIDECAR_ANNOTATION='sidecar.istio.io/inject: "false"'
    export K6_SIDECAR_ANNOTATION='sidecar.istio.io/inject: "false"'
  fi
  log "[$c] warm-up de carga (descartado)"
  GHZ_N=2000 GHZ_SKIP=0 run_job ghz "$conddir/_warmup_ghz.json" || true
  local rep
  for rep in $(seq 1 "$REPS"); do
    local rd="$conddir/rep$rep"; mkdir -p "$rd"
    log "[$c] desempenho rep $rep/$REPS (ghz+k6)"
    run_job ghz "$rd/ghz.json"
    ( sleep "$SETTLE_SECONDS"; collect_resources "$rd/top.txt" ) &
    run_job k6 "$rd/k6.log"; wait || true
  done
}

# ====================== metadados ======================
{
  echo "run_stamp_utc: $STAMP"; echo "conditions: $CONDITIONS"; echo "reps: $REPS"
  echo "ghz: n=$GHZ_N c=$GHZ_C conn=$GHZ_CONN skip=$GHZ_SKIP | k6: vus=$K6_VUS dur=$K6_DURATION"
  echo "context: $(kubectl config current-context 2>/dev/null)"
  istioctl version 2>/dev/null | head -3 || true
} > "$OUT/environment.txt"

# ====================== loop principal ======================
for c in $CONDITIONS; do
  conddir="$OUT/$c"; mkdir -p "$conddir"
  apply_condition "$c"
  [ "$RUN_SECURITY" = "1" ] && run_security "$c" "$conddir/security"
  [ "$RUN_PERF" = "1" ] && run_perf "$c" "$conddir"
done

log "Bateria concluida. Resultados em: $OUT"
log "Seguranca: $OUT/<cond>/security/*.csv | Desempenho: $OUT/<cond>/rep*/"
if command -v python >/dev/null 2>&1; then python "$SCRIPT_DIR/aggregate.py" "$OUT" 2>/dev/null || log "(agregacao de desempenho: ajustar aggregate.py para o layout C0-C4 se necessario)"; fi
