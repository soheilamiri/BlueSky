using BlueSky.Api.Domain.Buildings;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class ApartmentConfiguration : IEntityTypeConfiguration<Apartment>
{
    public void Configure(EntityTypeBuilder<Apartment> builder)
    {
        builder.ToTable("apartments", "public");

        builder.HasKey(apartment => apartment.Id);

        builder.Property(apartment => apartment.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(apartment => apartment.FloorId)
            .HasColumnName("floor_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(apartment => apartment.ApartmentNumber)
            .HasColumnName("apartment_number")
            .HasMaxLength(50)
            .IsRequired();

        builder.Property(apartment => apartment.Status)
            .HasColumnName("status")
            .HasMaxLength(30)
            .IsRequired();

        builder.HasIndex(apartment => apartment.FloorId);

        builder.HasOne(apartment => apartment.Floor)
            .WithMany(floor => floor.Apartments)
            .HasForeignKey(apartment => apartment.FloorId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_apartments_floor");
    }
}