using BlueSky.Api.Contracts.Contracts;

namespace BlueSky.Api.Services.Contracts;

public sealed record ContractRenewalResult(
    ContractRenewalResponse? Renewal,
    string? ErrorCode,
    string? ErrorMessage)
{
    public bool Succeeded => Renewal is not null;

    public static ContractRenewalResult Success(ContractRenewalResponse renewal)
        => new(renewal, null, null);

    public static ContractRenewalResult Failure(string code, string message)
        => new(null, code, message);
}
