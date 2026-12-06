namespace BlueSky.Api.Domain.Buildings;

public sealed class BuildingAdminAssignment
{
    public Guid Id { get; set; }

    public Guid BuildingId { get; set; }

    public Guid UserId { get; set; }

    public DateTimeOffset EffectiveFrom { get; set; }

    public DateTimeOffset? EffectiveTo { get; set; }

    public DateTimeOffset CreatedAt { get; set; }

    public Building Building { get; set; } = null!;

    public Identity.User User { get; set; } = null!;
}