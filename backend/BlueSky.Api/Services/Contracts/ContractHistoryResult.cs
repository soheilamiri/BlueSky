using BlueSky.Api.Contracts.Contracts;

namespace BlueSky.Api.Services.Contracts;

public sealed record ContractHistoryResult(
    ContractHistoryResponse? History,
    string? ErrorCode,
    string? ErrorMessage)
{
    public bool Succeeded => History is not null;

    public static ContractHistoryResult Success(ContractHistoryResponse history)
        => new(history, null, null);

    public static ContractHistoryResult Failure(string code, string message)
        => new(null, code, message);
}
