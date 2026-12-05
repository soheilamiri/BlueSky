namespace BlueSky.Api.Domain.Buildings;

public sealed class Building
{
    public Guid Id { get; set; }

    public Guid PhysicalAddressId { get; set; }

    public string BuildingPlateNumber { get; set; } = null!;

    public string Name { get; set; } = null!;

    public string Status { get; set; } = null!;

    public string Timezone { get; set; } = null!;

    public DateTimeOffset CreatedAt { get; set; }

    public PhysicalAddress PhysicalAddress { get; set; } = null!;
}
