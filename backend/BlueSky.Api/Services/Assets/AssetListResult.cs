using BlueSky.Api.Contracts.Assets;

namespace BlueSky.Api.Services.Assets;

public sealed record AssetListResult(
    IReadOnlyList<AssetResponse>? Assets,
    string? ErrorCode,
    string? ErrorMessage)
{
    public bool Succeeded => Assets is not null;

    public static AssetListResult Success(IReadOnlyList<AssetResponse> assets)
        => new(assets, null, null);

    public static AssetListResult Failure(string code, string message)
        => new(null, code, message);
}
