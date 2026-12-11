using BlueSky.Api.Contracts.Contracts;

namespace BlueSky.Api.Services.Contracts;

public sealed record ContractRevocationResult(
    ContractResponse? Contract,
    string? ErrorCode,
    string? ErrorMessage)
{
    public bool Succeeded => Contract is not null;

    public static ContractRevocationResult Success(ContractResponse contract)
        => new(contract, null, null);

    public static ContractRevocationResult Failure(string code, string message)
        => new(null, code, message);
}
