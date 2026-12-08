using BlueSky.Api.Domain.Identity;

namespace BlueSky.Api.Domain.Contracts;

public sealed class ContractRenewal
{
    public Guid Id { get; set; }

    public Guid ContractRecordId { get; set; }

    public DateOnly PreviousValidTo { get; set; }

    public DateOnly NewValidTo { get; set; }

    public DateTimeOffset RenewedAt { get; set; }

    public Guid RenewedByUserId { get; set; }

    public Contract Contract { get; set; } = null!;

    public User RenewedByUser { get; set; } = null!;
}
