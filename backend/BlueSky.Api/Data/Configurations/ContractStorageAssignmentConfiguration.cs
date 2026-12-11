using BlueSky.Api.Domain.Contracts;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class ContractStorageAssignmentConfiguration
    : IEntityTypeConfiguration<ContractStorageAssignment>
{
    public void Configure(EntityTypeBuilder<ContractStorageAssignment> builder)
    {
        builder.ToTable("contract_storage_assignments", "public");

        builder.HasKey(assignment => assignment.Id);

        builder.Property(assignment => assignment.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(assignment => assignment.BuildingId)
            .HasColumnName("building_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(assignment => assignment.ContractId)
            .HasColumnName("contract_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(assignment => assignment.StorageUnitId)
            .HasColumnName("storage_unit_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(assignment => assignment.ValidFrom)
            .HasColumnName("valid_from")
            .HasColumnType("date")
            .IsRequired();

        builder.Property(assignment => assignment.ValidTo)
            .HasColumnName("valid_to")
            .HasColumnType("date");

        builder.Property(assignment => assignment.CreatedAt)
            .HasColumnName("created_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        builder.HasIndex(assignment => new
            {
                assignment.BuildingId,
                assignment.ContractId,
                assignment.ValidFrom
            })
            .HasDatabaseName("ix_contract_storage_assignments_contract_period");

        builder.HasIndex(assignment => new
            {
                assignment.BuildingId,
                assignment.StorageUnitId,
                assignment.ValidFrom
            })
            .HasDatabaseName("ix_contract_storage_assignments_asset_period");

        builder.HasIndex(assignment => new
            {
                assignment.BuildingId,
                assignment.ContractId,
                assignment.StorageUnitId
            })
            .IsUnique()
            .HasFilter("valid_to IS NULL")
            .HasDatabaseName("uq_contract_storage_assignments_open_contract_asset");

        builder.HasOne(assignment => assignment.Contract)
            .WithMany(contract => contract.StorageAssignments)
            .HasForeignKey(assignment => new
            {
                assignment.ContractId,
                assignment.BuildingId
            })
            .HasPrincipalKey(contract => new
            {
                contract.Id,
                contract.BuildingId
            })
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_contract_storage_assignments_contract_building");

        builder.HasOne(assignment => assignment.StorageUnit)
            .WithMany(asset => asset.StorageAssignments)
            .HasForeignKey(assignment => new
            {
                assignment.StorageUnitId,
                assignment.BuildingId
            })
            .HasPrincipalKey(asset => new
            {
                asset.Id,
                asset.BuildingId
            })
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_contract_storage_assignments_storage_building");
    }
}
