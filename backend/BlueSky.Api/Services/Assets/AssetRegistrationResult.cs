using BlueSky.Api.Contracts.Assets;

namespace BlueSky.Api.Services.Assets;

public sealed record AssetRegistrationResult(
    AssetResponse? Asset,
    string? ErrorCode,
    string? ErrorMessage)
{
    public bool Succeeded => Asset is not null;

    public static AssetRegistrationResult Success(AssetResponse asset)
        => new(asset, null, null);

    public static AssetRegistrationResult Failure(string code, string message)
        => new(null, code, message);
}
