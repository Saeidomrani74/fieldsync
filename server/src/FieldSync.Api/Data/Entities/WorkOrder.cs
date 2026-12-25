namespace FieldSync.Api.Data.Entities;

public sealed class WorkOrder
{
    public Guid Id { get; set; }
    public Guid OwnerId { get; set; }
    public required string Title { get; set; }
    public required string Status { get; set; }
    public required string Notes { get; set; }
    public int ServerVersion { get; set; }
    public int TitleVersion { get; set; }
    public int StatusVersion { get; set; }
    public int NotesVersion { get; set; }
    public long Seq { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }
    public DateTimeOffset? DeletedAt { get; set; }
}
