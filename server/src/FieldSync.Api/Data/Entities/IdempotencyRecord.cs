namespace FieldSync.Api.Data.Entities;

public sealed class IdempotencyRecord
{
    public Guid Id { get; set; }
    public Guid OwnerId { get; set; }
    public required string IdempotencyKey { get; set; }
    public int StatusCode { get; set; }
    public required string ResponseJson { get; set; }
    public DateTimeOffset CreatedAt { get; set; }
}
