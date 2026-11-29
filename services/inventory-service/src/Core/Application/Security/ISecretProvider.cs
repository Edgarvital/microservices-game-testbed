namespace OnlineGame.InventoryService.Core.Application.Security;

public interface ISecretProvider
{
    Task<string> GetJwtSecretAsync();
}
