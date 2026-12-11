namespace BlueSky.Api.Contracts.Contracts;

public sealed class RevokeContractRequest
{
    public string Reason { get; init; } = string.Empty;
}
