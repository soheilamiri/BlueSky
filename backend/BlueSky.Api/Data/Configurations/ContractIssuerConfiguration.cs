using BlueSky.Api.Domain.Contracts;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class ContractIssuerConfiguration
    : IEntityTypeConfiguration<ContractIssuer>
{
    public void Configure(EntityTypeBuilder<ContractIssuer> builder)
    {
        builder.ToTable("contract_issuers", "public");

        builder.HasKey(issuer => issuer.Id);

        builder.Property(issuer => issuer.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(issuer => issuer.Name)
            .HasColumnName("name")
            .HasMaxLength(200)
            .IsRequired();
    }
}
