namespace BlueSky.Api.Domain.Contracts;

public sealed class Contract
{
    public Guid Id { get; set; }

    public Guid BuildingId { get; set; }

    public string ContractNumber { get; set; } = null!;

    public DateOnly StartDate { get; set; }

    public DateOnly EndDate { get; set; }

    public DateTimeOffset CreatedAt { get; set; }

    public Buildings.Building Building { get; set; } = null!;

    public ICollection<ContractRenewal> Renewals { get; set; }
        = new List<ContractRenewal>();
}
