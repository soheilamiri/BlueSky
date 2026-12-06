namespace BlueSky.Api.Domain.Buildings;

public sealed class BuildingEntrance
{
    public Guid Id { get; set; }

    public Guid BuildingId { get; set; }

    public string Name { get; set; } = null!;

    public string? PortalAccessCodeSecretReference { get; set; }
    public DateTimeOffset CreatedAt { get; set; }
    public Building Building { get; set; } = null!;
}