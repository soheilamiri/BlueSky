namespace BlueSky.Api.Domain.Contracts;

public sealed class ContractParkingAssignment
{
    public Guid Id { get; set; }

    public Guid BuildingId { get; set; }

    public Guid ContractId { get; set; }

    public Guid ParkingSpaceId { get; set; }

    public DateOnly ValidFrom { get; set; }

    public DateOnly? ValidTo { get; set; }

    public DateTimeOffset CreatedAt { get; set; }

    public Contract Contract { get; set; } = null!;

    public BlueSky.Api.Domain.Assets.Asset ParkingSpace { get; set; } = null!;
}
