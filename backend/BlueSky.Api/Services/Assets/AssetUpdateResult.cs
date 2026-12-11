using BlueSky.Api.Contracts.Assets;

namespace BlueSky.Api.Services.Assets;

public sealed record AssetUpdateResult(
    AssetResponse? Asset,
    string? ErrorCode,
    string? ErrorMessage)
{
    public bool Succeeded => Asset is not null;

    public static AssetUpdateResult Success(AssetResponse asset)
        => new(asset, null, null);

    public static AssetUpdateResult Failure(string code, string message)
        => new(null, code, message);
}
