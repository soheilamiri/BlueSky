namespace BlueSky.Api.Contracts.Contracts;

public sealed record ContractHistoryResponse(
    ContractResponse Contract,
    DateTimeOffset? RevokedAt,
    Guid? RevokedByUserId,
    string? RevocationReason,
    IReadOnlyList<ContractRenewalHistoryItemResponse> Renewals);

public sealed record ContractRenewalHistoryItemResponse(
    Guid RenewalId,
    DateOnly PreviousValidTo,
    DateOnly NewValidTo,
    DateTimeOffset RenewedAt,
    Guid RenewedByUserId);
