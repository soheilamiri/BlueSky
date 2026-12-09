namespace BlueSky.Api.Contracts.Contracts;

public sealed class RenewContractRequest
{
    public DateOnly NewValidTo { get; init; }
}
