namespace BlueSky.Api.Contracts.Assets;

public sealed class CreateAssetRequest
{
    public string AssetCode { get; init; } = string.Empty;

    public string Name { get; init; } = string.Empty;

    public string AssetType { get; init; } = string.Empty;

    public string Category { get; init; } = string.Empty;

    public string? Description { get; init; }

    public string Status { get; init; } = "Active";
}
