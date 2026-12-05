using BlueSky.Api.Data.Configurations;
using BlueSky.Api.Domain.Buildings;
using BlueSky.Api.Domain.Identity;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Data;

public sealed class BlueSkyDbContext(DbContextOptions<BlueSkyDbContext> options)
    : DbContext(options)
{
    public DbSet<User> Users => Set<User>();

    public DbSet<PhysicalAddress> PhysicalAddresses => Set<PhysicalAddress>();

    public DbSet<Building> Buildings => Set<Building>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.ApplyConfiguration(new UserConfiguration());
        modelBuilder.ApplyConfiguration(new PhysicalAddressConfiguration());
        modelBuilder.ApplyConfiguration(new BuildingConfiguration());

        base.OnModelCreating(modelBuilder);
    }
}
