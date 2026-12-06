using BlueSky.Api.Domain.Buildings;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class FloorConfiguration : IEntityTypeConfiguration<Floor>
{
    public void Configure(EntityTypeBuilder<Floor> builder)
    {
        builder.ToTable("floors", "public");

        builder.HasKey(floor => floor.Id);

        builder.Property(floor => floor.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(floor => floor.BuildingId)
            .HasColumnName("building_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(floor => floor.FloorLabel)
            .HasColumnName("floor_label")
            .HasMaxLength(50)
            .IsRequired();

        builder.HasIndex(floor => floor.BuildingId);

        builder.HasOne(floor => floor.Building)
            .WithMany()
            .HasForeignKey(floor => floor.BuildingId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_floors_building");
    }
}