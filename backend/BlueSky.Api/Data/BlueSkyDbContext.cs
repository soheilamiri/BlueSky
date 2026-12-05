using BlueSky.Api.Data.Configurations;
using BlueSky.Api.Domain.Identity;
using Microsoft.EntityFrameworkCore;

namespace BlueSky.Api.Data;

public sealed class BlueSkyDbContext(DbContextOptions<BlueSkyDbContext> options)
    : DbContext(options)
{
    public DbSet<User> Users => Set<User>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.ApplyConfiguration(new UserConfiguration());

        base.OnModelCreating(modelBuilder);
    }
}
