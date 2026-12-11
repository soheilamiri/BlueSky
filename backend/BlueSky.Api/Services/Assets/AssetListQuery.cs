namespace BlueSky.Api.Services.Assets;

public sealed record AssetListQuery(
    string? AssetType = null,
    string? Status = null,
    string? SearchTerm = null,
    int Page = 1,
    int PageSize = 50);
