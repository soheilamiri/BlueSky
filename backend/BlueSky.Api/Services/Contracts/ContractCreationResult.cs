using BlueSky.Api.Contracts.Contracts;

namespace BlueSky.Api.Services.Contracts;

public sealed record ContractCreationResult(
    ContractResponse? Contract,
    string? ErrorCode,
    string? ErrorMessage)
{
    public bool Succeeded => Contract is not null;

    public static ContractCreationResult Success(ContractResponse contract)
        => new(contract, null, null);

    public static ContractCreationResult Failure(string code, string message)
        => new(null, code, message);
}
