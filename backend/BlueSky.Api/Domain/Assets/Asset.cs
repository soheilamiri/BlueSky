using BlueSky.Api.Domain.Buildings;

namespace BlueSky.Api.Domain.Assets;

public sealed class Asset
{
    public Guid Id { get; set; }

    public Guid BuildingId { get; set; }

    public string AssetCode { get; set; } = null!;

    public string NormalizedAssetCode { get; set; } = null!;

    public string Name { get; set; } = null!;

    public string AssetType { get; set; } = null!;

    public string Category { get; set; } = null!;

    public string? Description { get; set; }

    public string Status { get; set; } = "Active";

    public DateTimeOffset CreatedAt { get; set; }

    public DateTimeOffset UpdatedAt { get; set; }

    public Building Building { get; set; } = null!;
}
