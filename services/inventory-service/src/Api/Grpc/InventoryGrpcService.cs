using Grpc.Core;
using OnlineGame.InventoryService.Core.Application.Repositories;
using OnlineGame.InventoryService.Core.Domain.Entities;
using OnlineGame.Inventory.V1;

namespace OnlineGame.InventoryService.Api.Grpc;

public sealed class InventoryGrpcService : global::OnlineGame.Inventory.V1.InventoryService.InventoryServiceBase
{
    private readonly IPlayerInventoryRepository _playerInventoryRepository;

    public InventoryGrpcService(IPlayerInventoryRepository playerInventoryRepository)
    {
        _playerInventoryRepository = playerInventoryRepository;
    }

    public override async Task<GetBattleStatsResponse> GetBattleStats(GetBattleStatsRequest request, ServerCallContext context)
    {
        if (!Guid.TryParse(request.PlayerId, out var playerId))
        {
            throw new RpcException(new Status(StatusCode.InvalidArgument, "playerId must be a valid GUID."));
        }

        var inventory = await _playerInventoryRepository.GetByPlayerIdAsync(playerId, context.CancellationToken);
        if (inventory is null)
        {
            throw new RpcException(new Status(StatusCode.NotFound, "Player inventory was not found."));
        }

        var maxHp = inventory.BaseHp + (inventory.Power / 2) + (inventory.BaseLevel * 10);
        var baseDamage = inventory.BaseAttack + (inventory.Power / 4);
        var moveSpeed = 5.0 + (inventory.BaseLevel * 0.2);

        var response = new GetBattleStatsResponse
        {
            MaxHp = maxHp,
            BaseDamage = baseDamage,
            MoveSpeed = moveSpeed
        };

        // Cada carta possuida vira um feitico. O arquetipo (comportamento) vem do
        // tipo da carta; o dano escala com o dano-base da carta e o nivel (evolucao).
        foreach (var owned in inventory.Cards.OrderBy(c => c.Card.Name))
        {
            response.Spells.Add(BuildSpell(owned, inventory.Power));
        }

        return response;
    }

    private static Spell BuildSpell(PlayerCard owned, int power)
    {
        var card = owned.Card;
        var kind = ResolveKind(card.Name);
        var levelMult = 1.0 + (0.15 * Math.Max(0, owned.CurrentLevel - 1));
        var damage = Math.Max(5, (int)Math.Round((card.BaseDamage / 5.0) * levelMult) + (power / 20));

        var spell = new Spell
        {
            Id = card.Id.ToString(),
            Name = card.Name,
            Kind = kind,
            Damage = damage
        };

        switch (kind)
        {
            case "Frost": // dano baixo, mas congela/reduz a velocidade do alvo
                spell.Speed = 16.0; spell.Radius = 0.8;
                spell.SlowFactor = 0.6; spell.SlowSeconds = 2.5; spell.CooldownMs = 1500;
                break;
            case "Lightning": // projetil rapido, dano alto, acerto preciso
                spell.Speed = 34.0; spell.Radius = 0.7;
                spell.CooldownMs = 1700;
                break;
            default: // Fireball: dano em area (raio maior), cadencia media
                spell.Speed = 18.0; spell.Radius = 1.6;
                spell.CooldownMs = 1100;
                break;
        }

        return spell;
    }

    private static string ResolveKind(string name)
    {
        var n = name.ToLowerInvariant();
        if (n.Contains("geada") || n.Contains("frost") || n.Contains("gelo")) return "Frost";
        if (n.Contains("tempestade") || n.Contains("raio") || n.Contains("lightning") || n.Contains("relampago")) return "Lightning";
        return "Fireball";
    }
}
