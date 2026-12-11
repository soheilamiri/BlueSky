namespace BlueSky.Api.Domain.Assets;

public sealed class AssetStatusHistory
{
    public Guid Id { get; set; }

    public Guid BuildingId { get; set; }

    public Guid AssetId { get; set; }

    public string PreviousStatus { get; set; } = null!;

    public string NewStatus { get; set; } = null!;

    public Guid ChangedByUserId { get; set; }

    public DateTimeOffset ChangedAt { get; set; }
}
