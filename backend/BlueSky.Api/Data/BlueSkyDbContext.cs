using BlueSky.Api.Data.Configurations;
using BlueSky.Api.Domain.Assets;
using BlueSky.Api.Domain.Buildings;
using BlueSky.Api.Domain.Contracts;
using BlueSky.Api.Domain.Identity;
using BlueSky.Api.Domain.Notifications;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Data;

public sealed class BlueSkyDbContext(DbContextOptions<BlueSkyDbContext> options)
    : DbContext(options)
{
    public DbSet<User> Users => Set<User>();

    public DbSet<UserExternalIdentity> UserExternalIdentities
        => Set<UserExternalIdentity>();

    public DbSet<PhysicalAddress> PhysicalAddresses => Set<PhysicalAddress>();

    public DbSet<Building> Buildings => Set<Building>();

    public DbSet<BuildingEntrance> BuildingEntrances => Set<BuildingEntrance>();

    public DbSet<BuildingAdminAssignment> BuildingAdminAssignments
        => Set<BuildingAdminAssignment>();

    public DbSet<Floor> Floors => Set<Floor>();

    public DbSet<Apartment> Apartments => Set<Apartment>();

    public DbSet<Asset> Assets => Set<Asset>();

    public DbSet<AssetStatusHistory> AssetStatusHistory => Set<AssetStatusHistory>();

    public DbSet<ContractParkingAssignment> ContractParkingAssignments
        => Set<ContractParkingAssignment>();

    public DbSet<ContractStorageAssignment> ContractStorageAssignments
        => Set<ContractStorageAssignment>();

    public DbSet<Contract> Contracts => Set<Contract>();

    public DbSet<ContractIssuer> ContractIssuers => Set<ContractIssuer>();

    public DbSet<ContractRenewal> ContractRenewalHistory => Set<ContractRenewal>();

    public DbSet<NotificationOutbox> NotificationOutbox => Set<NotificationOutbox>();

    public DbSet<NotificationFailureAlert> NotificationFailureAlerts => Set<NotificationFailureAlert>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.ApplyConfiguration(new UserConfiguration());
        modelBuilder.ApplyConfiguration(new UserExternalIdentityConfiguration());
        modelBuilder.ApplyConfiguration(new PhysicalAddressConfiguration());
        modelBuilder.ApplyConfiguration(new BuildingConfiguration());
        modelBuilder.ApplyConfiguration(new BuildingEntranceConfiguration());
        modelBuilder.ApplyConfiguration(new BuildingAdminAssignmentConfiguration());
        modelBuilder.ApplyConfiguration(new FloorConfiguration());
        modelBuilder.ApplyConfiguration(new ApartmentConfiguration());
        modelBuilder.ApplyConfiguration(new AssetConfiguration());
        modelBuilder.ApplyConfiguration(new AssetStatusHistoryConfiguration());
        modelBuilder.ApplyConfiguration(new ContractParkingAssignmentConfiguration());
        modelBuilder.ApplyConfiguration(new ContractStorageAssignmentConfiguration());
        modelBuilder.ApplyConfiguration(new ContractConfiguration());
        modelBuilder.ApplyConfiguration(new ContractIssuerConfiguration());
        modelBuilder.ApplyConfiguration(new ContractRenewalConfiguration());
        modelBuilder.ApplyConfiguration(new NotificationOutboxConfiguration());
        modelBuilder.ApplyConfiguration(new NotificationFailureAlertConfiguration());

        base.OnModelCreating(modelBuilder);
    }
}
