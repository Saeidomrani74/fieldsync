namespace FieldSync.Api.Data;

public interface IDatabaseHealthProbe
{
    Task<bool> CanConnectAsync(CancellationToken ct);
}

public sealed class EfDatabaseHealthProbe(AppDbContext db) : IDatabaseHealthProbe
{
    public Task<bool> CanConnectAsync(CancellationToken ct) =>
        db.Database.CanConnectAsync(ct);
}