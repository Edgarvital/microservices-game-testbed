#!/usr/bin/env bash
# Scans de postura (metrica de SEGURANCA da condicao de base / misconfiguration, e por condicao).
# Roda as ferramentas de varredura contra o cluster e coleta a pontuacao / numero e severidade de
# achados. Guarda a saida bruta por ferramenta e um resumo em CSV. Caracteriza a baseline (C0) e
# permite comparar a postura entre condicoes.
#
# Ferramentas (rodadas se presentes no PATH):
#   - trivy      (trivy k8s ...): vulnerabilidades + misconfiguracao
#   - kubescape  (kubescape scan framework NSA): postura vs hardening NSA/CISA
#   - kube-bench (kube-bench run): conformidade CIS do plano de controle/nos
#
# Uso: COND=c0 bash bench/attack/posture-scan.sh
# Saida: bench/results/<...>/posture_<COND>_<tool>.txt (bruto) + posture_<COND>.csv (resumo)
set -euo pipefail

NAMESPACE="${NAMESPACE:-onlinegame}"
COND="${COND:-c0}"
OUT_DIR="${OUT_DIR:-bench/results/security}"
mkdir -p "$OUT_DIR"
CSV="$OUT_DIR/posture_${COND}.csv"
echo "cond,tool,metric,value" > "$CSV"
log() { echo "[posture] $*" >&2; }

have() { command -v "$1" >/dev/null 2>&1; }

# ---- Trivy ----
if have trivy; then
  raw="$OUT_DIR/posture_${COND}_trivy.txt"
  log "trivy k8s (resumo)..."
  trivy k8s --report summary "$@" > "$raw" 2>&1 || true
  # Resumo por severidade. NOTA: o resumo de cluster do `trivy k8s` depende do node-collector
  # Job; se a tabela nao for emitida (ex.: RBAC/no unico), os contadores ficam 0. Ajuste do
  # formato da tabela fica como TODO; a postura citavel da baseline vem do Kubescape (NSA).
  for sev in CRITICAL HIGH MEDIUM LOW; do
    n="$(grep -ac "$sev" "$raw" || true)"
    echo "$COND,trivy,$sev,${n:-0}" >> "$CSV"
  done
else
  log "trivy ausente (instalar: https://aquasecurity.github.io/trivy)"; echo "$COND,trivy,disponivel,NO" >> "$CSV"
fi

# ---- Kubescape ----
if have kubescape; then
  raw="$OUT_DIR/posture_${COND}_kubescape.txt"
  log "kubescape scan framework NSA..."
  # 'cis' sozinho nao e um framework valido no kubescape 4.x (seria cis-aks-t1.2.0 etc.); NSA
  # e o hardening de proposito geral e roda no CLI. pretty-printer imprime a linha "Resource
  # Summary" com <recursos que falham> <total> <score de conformidade %>.
  kubescape scan framework NSA --format pretty-printer > "$raw" 2>&1 || true
  summary="$(grep -a 'Resource Summary' "$raw" | head -1 || true)"
  score="$(echo "$summary" | grep -aoE '[0-9]+(\.[0-9]+)?%' | tail -1 || true)"
  failed="$(echo "$summary" | grep -aoE '[0-9]+' | head -1 || true)"
  echo "$COND,kubescape,compliance_score,${score:-NA}" >> "$CSV"
  echo "$COND,kubescape,failed_resources,${failed:-NA}" >> "$CSV"
else
  log "kubescape ausente (instalar: https://kubescape.io)"; echo "$COND,kubescape,disponivel,NO" >> "$CSV"
fi

# ---- kube-bench ----
if have kube-bench; then
  raw="$OUT_DIR/posture_${COND}_kubebench.txt"
  log "kube-bench run..."
  kube-bench run > "$raw" 2>&1 || true
  for r in PASS FAIL WARN; do
    n="$(grep -ac "^\[$r\]\|$r" "$raw" 2>/dev/null || echo 0)"
    echo "$COND,kube-bench,$r,$n" >> "$CSV"
  done
else
  log "kube-bench ausente (roda como Job no cluster; ver documentacao/fase2/runbook.md)"; echo "$COND,kube-bench,disponivel,NO" >> "$CSV"
fi

log "resumo em $CSV (saidas brutas em $OUT_DIR/posture_${COND}_*.txt)"
log "NOTA: as extracoes de score/contagem sao best-effort; ajustar ao formato real das ferramentas no dry-run."
