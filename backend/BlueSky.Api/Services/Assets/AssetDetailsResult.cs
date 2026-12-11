using BlueSky.Api.Contracts.Assets;

namespace BlueSky.Api.Services.Assets;

public sealed record AssetDetailsResult(
    AssetResponse? Asset,
    string? ErrorCode,
    string? ErrorMessage)
{
    public bool Succeeded => Asset is not null;

    public static AssetDetailsResult Success(AssetResponse asset)
        => new(asset, null, null);

    public static AssetDetailsResult Failure(string code, string message)
        => new(null, code, message);
}
