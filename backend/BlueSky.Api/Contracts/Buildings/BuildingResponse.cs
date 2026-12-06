namespace BlueSky.Api.Contracts.Buildings;

public sealed record BuildingResponse(
    Guid Id,
    string Name,
    string BuildingPlateNumber,
    string Status,
    string Timezone,
    DateTimeOffset CreatedAt,
    PhysicalAddressResponse Address);

public sealed record PhysicalAddressResponse(
    Guid Id,
    string CountryCode,
    string? PostalCode,
    string City,
    string? Region,
    string StreetAddress,
    string? AddressLine2);
