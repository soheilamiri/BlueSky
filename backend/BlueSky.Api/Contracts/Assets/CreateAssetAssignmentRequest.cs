namespace BlueSky.Api.Contracts.Assets;

public sealed record CreateAssetAssignmentRequest(
    Guid AssetId,
    DateOnly ValidFrom);
