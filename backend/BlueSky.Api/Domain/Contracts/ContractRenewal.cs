namespace BlueSky.Api.Domain.Contracts;

public sealed class ContractRenewal
{
    public Guid Id { get; set; }

    public Guid ContractId { get; set; }

    public DateOnly PreviousStartDate { get; set; }

    public DateOnly PreviousEndDate { get; set; }

    public DateOnly NewStartDate { get; set; }

    public DateOnly NewEndDate { get; set; }

    public DateOnly EffectiveDate { get; set; }

    public DateTimeOffset CreatedAt { get; set; }

    public Contract Contract { get; set; } = null!;
}
