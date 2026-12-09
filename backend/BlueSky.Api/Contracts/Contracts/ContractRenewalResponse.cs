namespace BlueSky.Api.Contracts.Contracts;

public sealed record ContractRenewalResponse(
    Guid RenewalId,
    Guid ContractId,
    DateOnly PreviousValidTo,
    DateOnly NewValidTo,
    DateTimeOffset RenewedAt,
    Guid RenewedByUserId,
    ContractResponse Contract);
