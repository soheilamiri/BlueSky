using BlueSky.Api.Domain.Buildings;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class BuildingEntranceConfiguration
    : IEntityTypeConfiguration<BuildingEntrance>
{
    public void Configure(EntityTypeBuilder<BuildingEntrance> builder)
    {
        builder.ToTable("building_entrances", "public");

        builder.HasKey(entrance => entrance.Id);

        builder.Property(entrance => entrance.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(entrance => entrance.BuildingId)
            .HasColumnName("building_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(entrance => entrance.Name)
            .HasColumnName("name")
            .HasMaxLength(120)
            .IsRequired();

        builder.Property(entrance => entrance.PortalAccessCodeSecretReference)
            .HasColumnName("portal_access_code_secret_reference")
            .HasMaxLength(255);

        builder.Property(entrance => entrance.CreatedAt)
            .HasColumnName("created_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        builder.HasIndex(entrance => entrance.BuildingId);

        builder.HasOne(entrance => entrance.Building)
            .WithMany()
            .HasForeignKey(entrance => entrance.BuildingId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_building_entrances_building");
    }
}