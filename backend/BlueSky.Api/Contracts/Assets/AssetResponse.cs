namespace BlueSky.Api.Contracts.Assets;

public sealed record AssetResponse(
    Guid Id,
    Guid BuildingId,
    string AssetCode,
    string Name,
    string AssetType,
    string Category,
    string? Description,
    string Status,
    DateTimeOffset CreatedAt,
    DateTimeOffset UpdatedAt);
