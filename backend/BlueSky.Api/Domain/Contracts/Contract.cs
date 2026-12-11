using BlueSky.Api.Domain.Buildings;
using BlueSky.Api.Domain.Identity;

namespace BlueSky.Api.Domain.Contracts;

public sealed class Contract
{
    public Guid Id { get; set; }

    public Guid BuildingId { get; set; }

    public Guid IssuerId { get; set; }

    public string ContractId { get; set; } = null!;

    public string NormalizedContractId { get; set; } = null!;

    public Guid ApartmentId { get; set; }

    public Guid? HolderUserId { get; set; }

    public DateOnly ValidFrom { get; set; }

    public DateOnly ValidTo { get; set; }

    public string Status { get; set; } = null!;

    public DateTimeOffset? RevokedAt { get; set; }

    public Guid? RevokedByUserId { get; set; }

    public string? RevocationReason { get; set; }

    public DateTimeOffset CreatedAt { get; set; }

    public DateTimeOffset UpdatedAt { get; set; }

    public Building Building { get; set; } = null!;

    public ContractIssuer Issuer { get; set; } = null!;

    public Apartment Apartment { get; set; } = null!;

    public User? HolderUser { get; set; }

    public User? RevokedByUser { get; set; }

    public ICollection<ContractRenewal> Renewals { get; set; }
        = new List<ContractRenewal>();

    public ICollection<ContractParkingAssignment> ParkingAssignments { get; set; }
        = new List<ContractParkingAssignment>();

    public ICollection<ContractStorageAssignment> StorageAssignments { get; set; }
        = new List<ContractStorageAssignment>();
}
