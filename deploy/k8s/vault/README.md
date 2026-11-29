# Flag de gestao de segredos (C2 - Vault)

Contramedida de **gestao dinamica de segredos** (eixo C2). O segredo de assinatura do JWT (HS256,
compartilhado por auth e inventory) sai do Secret nativo do Kubernetes (base64, extraivel) e passa a
ser servido pelo **HashiCorp Vault**, com a troca controlada pela feature flag `Secrets:Provider`.

- Codigo: `auth-service` e `inventory-service` ja resolvem o segredo via `ISecretProvider`
  (Local vs Vault). O matchmaking e anonimo, nao usa o segredo.
- `vault-dev.yaml`: sobe o Vault (modo dev, testbed) + um Job que grava o segredo em
  `secret/onlinegame/auth` (campo `jwtSecret`). **Mesmo path** nos dois servicos -> compartilham o HS256.

## Ligar o C2

```bash
# 1. subir o Vault e semear o segredo
kubectl apply -f deploy/k8s/vault/vault-dev.yaml

# 2. apontar auth e inventory para o Vault (mapeamento .NET: Secrets:Provider -> Secrets__Provider)
kubectl set env deploy/auth-service      -n onlinegame Secrets__Provider=Vault Vault__Address=http://vault:8200 Vault__Token=root
kubectl set env deploy/inventory-service -n onlinegame Secrets__Provider=Vault Vault__Address=http://vault:8200 Vault__Token=root

# 3. blank do campo estatico no Secret do K8s (o valor real agora vive no Vault; isso faz o A3
#    evidenciar a diferenca: em C2 o Secret nao entrega mais um segredo utilizavel)
kubectl patch secret auth-service-secret      -n onlinegame -p '{"stringData":{"JWT_SECRET":""}}'
kubectl patch secret inventory-service-secret -n onlinegame -p '{"stringData":{"Jwt__Secret":""}}'

kubectl rollout restart deploy/auth-service deploy/inventory-service -n onlinegame
```

## Desligar o C2 (volta a baseline Local)

```bash
kubectl set env deploy/auth-service deploy/inventory-service -n onlinegame Secrets__Provider=Local Vault__Address- Vault__Token-
kubectl apply -f deploy/k8s/auth-service/secret.yaml
kubectl apply -f deploy/k8s/inventory-service/secret.yaml
kubectl rollout restart deploy/auth-service deploy/inventory-service -n onlinegame
```

## Metrica de seguranca (ataque A3)

`bench/attack/secret-extract.sh` mede se o segredo HS256 esta **extraivel do Secret do K8s**:
- **C0:** `static_present=YES` (base64 reversivel na hora) e, com `REUSE=1`, forja um token aceito pelo
  inventory -> **reuso bem-sucedido, raio de impacto ilimitado**.
- **C2:** `static_present=NO` (o campo foi esvaziado; o segredo real esta no Vault) -> extrair exige
  comprometer a auth do Vault.

## Sobre "raio de impacto" / TTL (honestidade de escopo)

O que esta implementado da, de forma limpa, a metrica **binaria** "segredo estatico presente (S/N)" e a
demonstracao de **reuso** (A3). A quantificacao da **janela de validade (TTL)** do segredo exige que o
valor seja rotacionado no Vault e que os servicos o releiam em tempo de execucao (hot-reload do
`IssuerSigningKey`, hoje resolvido no startup). Refinamentos previstos, a decidir se entram no escopo:
1. rotacionar o `jwtSecret` no Vault em intervalo fixo + hot-reload nos servicos -> blast radius = intervalo;
2. ou usar **segredos dinamicos do Vault** (engine de banco) para credenciais de curta duracao com TTL real.

## Nota de ambiente

Modo **dev** do Vault (in-memory, KV v2 em `secret/`, root token fixo `root`) e adequado ao **testbed
controlado**, nao a producao. Para a campanha final, considerar Vault com storage persistente e
Kubernetes auth (token por service account) em vez do root token - ver `documentacao/fase2/runbook.md`.
