namespace BlueSky.Api.Contracts.Contracts;

public sealed record ContractResponse(
    Guid Id,
    Guid BuildingId,
    Guid IssuerId,
    string ContractId,
    Guid ApartmentId,
    Guid? HolderUserId,
    DateOnly ValidFrom,
    DateOnly ValidTo,
    string Status,
    DateTimeOffset CreatedAt,
    DateTimeOffset UpdatedAt,
    DateTimeOffset? RevokedAt = null,
    Guid? RevokedByUserId = null,
    string? RevocationReason = null);
