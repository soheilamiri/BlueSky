namespace BlueSky.Api.Contracts.Assets;

public sealed record AssetAssignmentResponse(
    Guid AssignmentId,
    Guid ContractId,
    Guid AssetId,
    string AssetType,
    string AssetCode,
    string AssetName,
    DateOnly ValidFrom,
    DateOnly? ValidTo,
    DateTimeOffset CreatedAt);
