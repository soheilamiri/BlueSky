using BlueSky.Api.Data.Configurations;
using BlueSky.Api.Domain.Buildings;
using BlueSky.Api.Domain.Identity;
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

        base.OnModelCreating(modelBuilder);
    }
}
