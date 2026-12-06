using System.ComponentModel.DataAnnotations;

namespace BlueSky.Api.Contracts.Buildings;

public sealed class CreateBuildingRequest
{
    [Required]
    [StringLength(150)]
    public string Name { get; init; } = string.Empty;

    [Required]
    [StringLength(50)]
    public string BuildingPlateNumber { get; init; } = string.Empty;

    [Required]
    [StringLength(100)]
    [IanaTimeZone]
    public string Timezone { get; init; } = string.Empty;

    [Required]
    public CreatePhysicalAddressRequest Address { get; init; } = new();
}

public sealed class CreatePhysicalAddressRequest
{
    [Required]
    [RegularExpression("^[A-Z]{2}$")]
    public string CountryCode { get; init; } = string.Empty;

    [StringLength(20)]
    public string? PostalCode { get; init; }

    [Required]
    [StringLength(120)]
    public string City { get; init; } = string.Empty;

    [StringLength(120)]
    public string? Region { get; init; }

    [Required]
    [StringLength(255)]
    public string StreetAddress { get; init; } = string.Empty;

    [StringLength(255)]
    public string? AddressLine2 { get; init; }
}
