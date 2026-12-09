namespace BlueSky.Api.Contracts.Contracts;

public sealed class CreateContractRequest
{
    public Guid IssuerId { get; init; }

    public string ContractId { get; init; } = string.Empty;

    public Guid ApartmentId { get; init; }

    public Guid? HolderUserId { get; init; }

    public DateOnly ValidFrom { get; init; }

    public DateOnly ValidTo { get; init; }
}
