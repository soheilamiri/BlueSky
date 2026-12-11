using BlueSky.Api.Domain.Contracts;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class ContractConfiguration : IEntityTypeConfiguration<Contract>
{
    public void Configure(EntityTypeBuilder<Contract> builder)
    {
        builder.ToTable("contracts", "public");

        builder.HasKey(contract => contract.Id);

        builder.HasAlternateKey(contract => new { contract.Id, contract.BuildingId })
            .HasName("uq_contracts_id_building");

        builder.Property(contract => contract.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(contract => contract.BuildingId)
            .HasColumnName("building_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(contract => contract.IssuerId)
            .HasColumnName("issuer_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(contract => contract.ContractId)
            .HasColumnName("contract_id")
            .IsRequired();

        builder.Property(contract => contract.NormalizedContractId)
            .HasColumnName("normalized_contract_id")
            .IsRequired();

        builder.Property(contract => contract.ApartmentId)
            .HasColumnName("apartment_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(contract => contract.HolderUserId)
            .HasColumnName("holder_user_id")
            .HasColumnType("uuid");

        builder.Property(contract => contract.ValidFrom)
            .HasColumnName("valid_from")
            .HasColumnType("date")
            .IsRequired();

        builder.Property(contract => contract.ValidTo)
            .HasColumnName("valid_to")
            .HasColumnType("date")
            .IsRequired();

        builder.Property(contract => contract.Status)
            .HasColumnName("status")
            .HasMaxLength(30)
            .IsRequired();

        builder.Property(contract => contract.RevokedAt)
            .HasColumnName("revoked_at")
            .HasColumnType("timestamp with time zone");

        builder.Property(contract => contract.RevokedByUserId)
            .HasColumnName("revoked_by_user_id")
            .HasColumnType("uuid");

        builder.Property(contract => contract.RevocationReason)
            .HasColumnName("revocation_reason");

        builder.Property(contract => contract.CreatedAt)
            .HasColumnName("created_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        builder.Property(contract => contract.UpdatedAt)
            .HasColumnName("updated_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        builder.HasIndex(contract => new
            {
                contract.BuildingId,
                contract.NormalizedContractId
            })
            .IsUnique()
            .HasDatabaseName("uq_contracts_building_normalized_contract_id");

        builder.HasIndex(contract => new
            {
                contract.BuildingId,
                contract.HolderUserId
            })
            .IsUnique()
            .HasFilter("holder_user_id IS NOT NULL")
            .HasDatabaseName("uq_contracts_building_holder_user");

        builder.HasIndex(contract => contract.IssuerId)
            .HasDatabaseName("ix_contracts_issuer_id");

        builder.HasIndex(contract => contract.ApartmentId)
            .HasDatabaseName("ix_contracts_apartment_id");

        builder.HasIndex(contract => contract.HolderUserId)
            .HasDatabaseName("ix_contracts_holder_user_id");

        builder.HasOne(contract => contract.Building)
            .WithMany()
            .HasForeignKey(contract => contract.BuildingId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_contracts_building");

        builder.HasOne(contract => contract.Issuer)
            .WithMany(issuer => issuer.Contracts)
            .HasForeignKey(contract => contract.IssuerId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_contracts_issuer");

        builder.HasOne(contract => contract.Apartment)
            .WithMany()
            .HasForeignKey(contract => contract.ApartmentId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_contracts_apartment");

        builder.HasOne(contract => contract.HolderUser)
            .WithMany()
            .HasForeignKey(contract => contract.HolderUserId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_contracts_holder_user");

        builder.HasOne(contract => contract.RevokedByUser)
            .WithMany()
            .HasForeignKey(contract => contract.RevokedByUserId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_contracts_revoked_by_user");
    }
}
