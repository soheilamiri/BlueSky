using BlueSky.Api.Domain.Buildings;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class BuildingConfiguration : IEntityTypeConfiguration<Building>
{
    public void Configure(EntityTypeBuilder<Building> builder)
    {
        builder.ToTable("buildings", "public");

        builder.HasKey(building => building.Id);

        builder.Property(building => building.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(building => building.PhysicalAddressId)
            .HasColumnName("physical_address_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(building => building.BuildingPlateNumber)
            .HasColumnName("building_plate_number")
            .HasMaxLength(50)
            .IsRequired();

        builder.Property(building => building.Name)
            .HasColumnName("name")
            .HasMaxLength(150)
            .IsRequired();

        builder.Property(building => building.Status)
            .HasColumnName("status")
            .HasMaxLength(30)
            .IsRequired();

        builder.Property(building => building.Timezone)
            .HasColumnName("timezone")
            .HasMaxLength(100)
            .IsRequired();

        builder.Property(building => building.CreatedAt)
            .HasColumnName("created_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        builder.HasIndex(building => new
            {
                building.PhysicalAddressId,
                building.BuildingPlateNumber
            })
            .IsUnique()
            .HasDatabaseName("uq_buildings_address_plate");

        builder.HasOne(building => building.PhysicalAddress)
            .WithMany(address => address.Buildings)
            .HasForeignKey(building => building.PhysicalAddressId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_buildings_physical_address");
    }
}
