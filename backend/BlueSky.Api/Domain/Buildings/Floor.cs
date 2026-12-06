namespace BlueSky.Api.Domain.Buildings;

public sealed class Floor
{
    public Guid Id { get; set; }

    public Guid BuildingId { get; set; }

    public string FloorLabel { get; set; } = null!;

    public Building Building { get; set; } = null!;

    public ICollection<Apartment> Apartments { get; set; } = new List<Apartment>();
}