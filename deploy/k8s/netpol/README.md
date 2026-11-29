# Flag de isolamento de rede (C3 - Network Policies, Zero Trust)

Esta pasta implementa a **feature flag** da contramedida de **politicas de rede** (eixo C3 do mestrado),
no mesmo espirito da flag de mTLS em `../mesh/`:

- **Ligar C3:** `kubectl apply -f deploy/k8s/netpol/`
- **Desligar C3:** `kubectl delete -f deploy/k8s/netpol/`

Os **servicos e suas imagens nao mudam** - so entram/saem objetos `NetworkPolicy`. Isso isola a
politica de rede como unica variavel do cenario.

## Pre-requisito critico: CNI com enforcement

`NetworkPolicy` so tem efeito se o CNI do cluster a aplicar. **O kindnet (kind) e o flannel (k3s
padrao) NAO aplicam** - as policies seriam aceitas pela API e ignoradas (falso "verde"). Usar **Calico**:
- **kind (dry-run local):** criar o cluster sem o CNI default e instalar o Calico, ou usar a config
  `kind create cluster --config` com `disableDefaultCNI: true` + Calico.
- **k3s (nuvem):** subir com `--flannel-backend=none --disable-network-policy` e instalar o Calico
  (ver `documentacao/fase2/runbook.md`).

## Desenho: default-deny + allow explicito

- `default-deny.yaml`: nega todo ingress e egress no namespace `onlinegame`; libera so o DNS.
- `allow.yaml`: libera **apenas** as conexoes legitimas, extraidas dos ConfigMaps (fonte da verdade).

Grafo de comunicacao real (cada aresta vira egress na origem + ingress no destino):

| Origem | Destino | Porta | Protocolo |
|--------|---------|:-----:|-----------|
| matchmaking-service | inventory-service | 8080 | REST |
| battle-service | inventory-service | 8081 | gRPC |
| matchmaking-service | redis | 6379 | TCP |
| battle-service | redis | 6379 | TCP |
| auth-service | auth-db | 5432 | Postgres |
| inventory-service | inventory-db | 5432 | Postgres |
| matchmaking-service | matchmaking-db | 5432 | Postgres |
| loadgen (k6) | matchmaking-service | 8080 | REST |
| loadgen (ghz) | inventory-service | 8081 | gRPC |

O que **nao** esta nessa tabela fica **bloqueado**. Ex.: um pod qualquer nao alcanca o
`inventory-service:8081`, os bancos nem o `redis` - e isso que a contramedida protege.

## Pontos de atencao

1. **loadgen:** os Jobs de carga do `bench/run.sh` precisam da label `role=loadgen` para passar no
   C3 (integracao do harness, a fazer). Sem ela, a carga e bloqueada de proposito.
2. **Cliente externo / WebSocket do battle:** o ingress norte-sul real entra pelo Istio Ingress
   Gateway; a liberacao viria do namespace do gateway. No experimento, a carga e in-cluster (loadgen),
   entao o battle:8080 so recebe trafego externo via gateway (fora do escopo destas policies).
3. **auth nao usa redis:** confirmado nos ConfigMaps (o `redis` e so de matchmaking/battle).

## Metrica de seguranca do C3 (teste de movimento lateral)

`bench/attack/lateral-move.sh` sobe um pod "comprometido" (sem labels legitimos) e tenta alcancar os
alvos internos. Esperado: **tudo OPEN em C0, tudo BLOCKED em C3**. A diferenca e a eficacia.

```bash
COND=c0 bash bench/attack/lateral-move.sh      # baseline: espera OPEN
kubectl apply -f deploy/k8s/netpol/            # liga C3 (requer Calico)
COND=c3 bash bench/attack/lateral-move.sh      # espera BLOCKED
```

## Status

Artefatos escritos a partir do grafo real; **ainda nao validados em cluster** (sem cluster nesta
maquina). Validar no dry-run local (kind + Calico) antes da campanha de nuvem.
