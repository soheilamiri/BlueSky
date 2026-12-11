using BlueSky.Api.Contracts.Assets;

namespace BlueSky.Api.Services.Assets;

public sealed record AssetListResult(
    IReadOnlyList<AssetResponse>? Assets,
    string? ErrorCode,
    string? ErrorMessage,
    int TotalCount = 0,
    int Page = 1,
    int PageSize = 50)
{
    public bool Succeeded => Assets is not null;

    public static AssetListResult Success(IReadOnlyList<AssetResponse> assets)
        => new(assets, null, null, assets.Count, 1, Math.Max(assets.Count, 1));

    public static AssetListResult Success(
        IReadOnlyList<AssetResponse> assets,
        int totalCount,
        int page,
        int pageSize)
        => new(assets, null, null, totalCount, page, pageSize);

    public static AssetListResult Failure(string code, string message)
        => new(null, code, message);
}
