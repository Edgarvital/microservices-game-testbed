# Bateria completa C0-C4 (seguranca + desempenho) - rodada local (kind)

Primeira execucao da bateria COMPLETA do `bench/experiment.sh`: as 5 condicoes, com as duas
metricas (seguranca e desempenho) no mesmo ambiente. Ambiente **local (kind, no unico)**: numeros de
desempenho **preliminares** (loopback, host compartilhado); a rodada em nuvem (multi-no dedicado)
produz os numeros finais. A **matriz de seguranca** e valida (comportamento binario, independe do ruido).

## Ambiente

- kind (single-node) + Calico (CNI/NetworkPolicy) + Istio 1.32 (minimal, native sidecars).
- 4 servicos (auth, inventory, matchmaking, battle) + 3 Postgres + Redis + Vault (dev).
- Carga: ghz (gRPC battle->inventory GetBattleStats) e k6 (REST ->matchmaking /join). REPS=5.

## Condicoes

| Cond | mTLS (Istio) | Vault | NetworkPolicy |
|------|:---:|:---:|:---:|
| C0 baseline | - | - | - |
| C1 | X | - | - |
| C2 | - | X | - |
| C3 | - | - | X |
| C4 defense-in-depth | X | X | X |

## Matriz de SEGURANCA (medida, binaria)

| Cond | A1 movimento lateral | A2 confidencialidade east-west | A3 segredo estatico |
|------|----------------------|--------------------------------|---------------------|
| C0 | ABERTO (6/6 alvos) | texto claro legivel | presente + reuso ACEITO (HTTP 200) |
| C1 | aberto\* | **cifrado** | presente + reuso aceito |
| C2 | aberto | texto claro | **ausente (no Vault)** |
| C3 | **BLOQUEADO (6/6)** | (sem trafego)\*\* | presente, mas reuso bloqueado pela rede |
| C4 | **BLOQUEADO (6/6)** | **cifrado** | **ausente** |

Leitura (defesa em profundidade): **so o netpol (C3/C4) bloqueia movimento lateral; so o mTLS
(C1/C4) cifra; so o Vault (C2/C4) protege o segredo**; C4 cobre os tres eixos.

\* Em C1 o `nc` conecta no nivel TCP (o sidecar aceita a conexao antes do mTLS); o mTLS protege a
confidencialidade/integridade dos dados (ver A2), nao a alcancabilidade L3/4 - essa e a funcao do netpol.
\*\* Em C3 o gerador de trafego (loadgen) nao tem rota liberada a inventory:8080 pelo proprio netpol,
entao nao ha trafego a capturar; o "sem trafego" nao e cifragem.

## Matriz de DESEMPENHO (preliminar, kind; media de 5 reps)

gRPC (battle -> inventory) e REST (-> matchmaking). avg/p95 em ms, rps = req/s.

| Cond | gRPC avg | gRPC p95 | gRPC rps | REST avg | REST p95 | REST rps |
|------|---------:|---------:|---------:|---------:|---------:|---------:|
| C0 | 85.3 | 187.7 | 285.6 | 49.0 | 91.1 | 402.9 |
| C1 | 115.3 | 303.7 | 201.5 | 95.3 | 171.6 | 208.0 |
| C2 | 83.5 | 188.1 | 272.4 | 54.3 | 101.8 | 380.5 |
| C3 | 81.5 | 185.4 | 287.0 | 47.3 | 85.6 | 425.6 |
| C4 | 111.8 | 288.1 | 210.7 | 94.3 | 166.8 | 209.9 |

Leitura: **o mTLS (C1/C4) e o custo dominante** (gRPC +~35% de latencia e -~30% de vazao; REST
+~94% de latencia e -~48% de vazao - o REST atravessa mais saltos no mesh). **Vault (C2) e network
policies (C3) tem impacto desprezivel** no regime permanente. **C4 ~= C1** (mesh/mTLS domina; somar
Vault+netpol sobre o mTLS quase nao muda o desempenho).

Nota: aqui C0->C1 inclui o custo do SIDECAR + da cripto (comparacao "A->C"). O custo ISOLADO da
criptografia (~5%) sai no desenho A/B/C do `bench/run.sh` (B->C). Em nuvem multi-no, o overhead
relativo tende a cair (a latencia de rede fisica dilui o custo fixo do Envoy).

## Postura do cluster (baseline C0)

Varredura rodada com Trivy e Kubescape (instalados via winget; cache do Trivy no D:). Resultado
citavel (em `bench/results/posture/posture_c0.csv`):

- **Kubescape, framework NSA: 50,90% de conformidade** (30 de 221 recursos falham; 6 de 26
  controles passam; cobertura de 83%, pois 2 controles de nuvem/kubelet nao sao avaliaveis pelo
  CLI em kind). Falhas tipicas do baseline desprotegido: filesystem de contêiner imutavel (10%),
  criptografia de etcd/secrets (0%), audit logs (0%), PSP (0%). Caracteriza bem a postura fraca de
  um cluster sem endurecimento.
- Trivy: o relatorio bruto foi gerado, mas o resumo de cluster do `trivy k8s` depende do
  node-collector e a tabela por severidade ainda precisa de ajuste de parsing (os contadores do CSV
  sao artefato de grep, nao achados reais). TODO documentado no script; o numero de postura citavel
  vem do Kubescape.

## Pendencias

- Numeros finais de desempenho: rodada em nuvem (Hetzner, sob aval de gasto).
- Trivy: ajustar o parsing da tabela de severidade do `trivy k8s` (node-collector) p/ contagem real.
- kube-bench: roda como Job no cluster (nao instalado localmente); opcional p/ CIS do plano de controle.
