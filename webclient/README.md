# Cliente web de dev (`webclient/`)

Página única (`index.html`, HTML + JS puro, sem build) para **consumir os microsserviços pelo
navegador**: registrar jogadores, ver inventário, entrar na fila e **acompanhar a batalha ao vivo**
pelo WebSocket. Serve para testar a aplicação à mão e para ter algo visual de demonstração.

> É ferramenta de desenvolvimento, **fora da medição** do experimento. A carga dos testes de
> desempenho continua sendo o ghz/k6; o browser não entra nas condições C0-C4.

## O que ele exercita

| Passo | Chamada | Serviço |
|------|---------|---------|
| Entrar | `POST /api/auth/guest/register` (ou `login`) `{deviceId}` → `{accessToken, playerId}` | auth |
| Inventário | `GET /api/inventory/{playerId}` (Bearer) | inventory (REST) |
| Fila | `POST /api/matchmaking/join {playerId}`, depois `GET /api/matchmaking/status/{playerId}` | matchmaking |
| Batalha | WebSocket `…/ws?matchId=&playerId=` (recebe o estado, envia `Move`/`CastSpell`) | battle |

O matchmaking casa **2 jogadores**, por isso a página tem os slots A e B e um botão "partida
automática" que registra os dois, põe na fila e conecta os dois WebSockets. A conexão do WS tenta
de novo algumas vezes, porque a *room* do battle nasce de forma assíncrona (evento Redis + gRPC) e
pode não existir no instante em que o cliente conecta.

## Batalha e simulação (auto-duelo)

A arena é renderizada no canvas a partir dos snapshots 30Hz do battle. Após a "partida automática",
o cliente dispara sozinho um **auto-duelo**: ele pilota A e B pelos inputs `Move`/`CastSpell` que já
existem no protocolo (circulam e lançam magia no cooldown), até o HP de um zerar. Dá para parar/
retomar no botão **Simular (auto-duelo)**, ou controlar um jogador à mão (rádio A/B + clique na
arena para mover, botão para lançar magia).

Recursos visuais: sprites dos jogadores, bola de fogo com brilho na cor do dono, anel de recarga do
feitiço, barra de HP, números de dano flutuantes, partículas de impacto e banner de vencedor. Tudo
no cliente, **sem tocar nos serviços medidos**.

> **Assets:** os sprites são **CC0** (pacote *Tiny Dungeon* do Kenney); ver `assets/CREDITS.txt`.
> O projétil e o fundo são desenhados por código (canvas), então faltar um PNG em `assets/` apenas
> cai no desenho vetorial, sem quebrar nada.

## Como rodar (Docker Compose)

Os serviços .NET ganham **CORS liberado só em `Development`** (ver os `Program.cs`), para o browser
chamar direto. O WebSocket do battle já aceita qualquer origem.

```bash
# 1. sobe a stack (na raiz do repo)
docker compose -f deploy/docker-compose.yml up --build -d

# 2. serve a página (origem http, evita restrições de file://)
python -m http.server 8090 --directory webclient
# abra http://localhost:8090  e clique em "Partida automatica"
```

> O `http.server` não manda cabeçalho de cache, então, ao editar o `index.html`, faça **hard refresh**
> (Ctrl+Shift+R) para o navegador não servir a versão antiga.

As URLs padrão já apontam para as portas publicadas do compose (auth 8080, inventory 8081,
matchmaking 8082, battle ws 8083). O seletor **Ambiente** troca entre compose, kind (via
`kubectl port-forward`) e **Custom/nuvem** (URLs editáveis).

## Contra o cluster kind ou a nuvem

- **kind:** `kubectl port-forward` de cada serviço para as portas acima, então escolha "kind". (O
  CORS dev-gated só vale se os serviços rodarem em `Development`; em `Production` use o proxy/ingress.)
- **Nuvem:** escolha "Custom" e cole as URLs do ingress.
