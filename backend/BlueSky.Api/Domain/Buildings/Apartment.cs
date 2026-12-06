namespace BlueSky.Api.Domain.Buildings;

public sealed class Apartment
{
    public Guid Id { get; set; }

    public Guid FloorId { get; set; }

    public string ApartmentNumber { get; set; } = null!;

    public string Status { get; set; } = null!;

    public Floor Floor { get; set; } = null!;
}