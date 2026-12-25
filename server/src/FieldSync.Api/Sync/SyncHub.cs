using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;

namespace FieldSync.Api.Sync;

[Authorize]
public sealed class SyncHub : Hub
{
    public const string HubPath = "/hubs/sync";
    public const string SyncHintMethod = "SyncHint";

    public static string UserGroup(Guid userId) => $"user:{userId}";

    public override async Task OnConnectedAsync()
    {
        var userId = Context.User?.FindFirstValue(ClaimTypes.NameIdentifier)
                     ?? Context.User?.FindFirstValue("sub");
        if (Guid.TryParse(userId, out var ownerId))
        {
            await Groups.AddToGroupAsync(Context.ConnectionId, UserGroup(ownerId));
        }

        await base.OnConnectedAsync();
    }
}
