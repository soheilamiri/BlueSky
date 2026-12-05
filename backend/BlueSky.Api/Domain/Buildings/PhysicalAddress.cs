namespace BlueSky.Api.Domain.Buildings;

public sealed class PhysicalAddress
{
    public Guid Id { get; set; }

    public string CountryCode { get; set; } = null!;

    public string? PostalCode { get; set; }

    public string City { get; set; } = null!;

    public string? Region { get; set; }

    public string StreetAddress { get; set; } = null!;

    public string? AddressLine2 { get; set; }

    public ICollection<Building> Buildings { get; set; } = new List<Building>();
}
