namespace BlueSky.Api.Contracts.Assets;

/// <summary>
/// Full replacement of mutable asset fields. All fields are required except
/// Description, which may be null or whitespace to clear it.
/// </summary>
public sealed record UpdateAssetRequest
{
    public string AssetCode { get; init; } = string.Empty;

    public string Name { get; init; } = string.Empty;

    public string AssetType { get; init; } = string.Empty;

    public string Category { get; init; } = string.Empty;

    public string? Description { get; init; }

    public string Status { get; init; } = string.Empty;
}
