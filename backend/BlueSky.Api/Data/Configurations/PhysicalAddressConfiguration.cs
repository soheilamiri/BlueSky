using BlueSky.Api.Domain.Buildings;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class PhysicalAddressConfiguration : IEntityTypeConfiguration<PhysicalAddress>
{
    public void Configure(EntityTypeBuilder<PhysicalAddress> builder)
    {
        builder.ToTable("physical_addresses", "public");

        builder.HasKey(address => address.Id);

        builder.Property(address => address.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(address => address.CountryCode)
            .HasColumnName("country_code")
            .HasMaxLength(2)
            .IsRequired();

        builder.Property(address => address.PostalCode)
            .HasColumnName("postal_code")
            .HasMaxLength(20);

        builder.Property(address => address.City)
            .HasColumnName("city")
            .HasMaxLength(120)
            .IsRequired();

        builder.Property(address => address.Region)
            .HasColumnName("region")
            .HasMaxLength(120);

        builder.Property(address => address.StreetAddress)
            .HasColumnName("street_address")
            .HasMaxLength(255)
            .IsRequired();

        builder.Property(address => address.AddressLine2)
            .HasColumnName("address_line_2")
            .HasMaxLength(255);
    }
}
