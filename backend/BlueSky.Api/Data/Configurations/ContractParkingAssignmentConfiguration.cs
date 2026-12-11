using BlueSky.Api.Domain.Contracts;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class ContractParkingAssignmentConfiguration
    : IEntityTypeConfiguration<ContractParkingAssignment>
{
    public void Configure(EntityTypeBuilder<ContractParkingAssignment> builder)
    {
        builder.ToTable("contract_parking_assignments", "public");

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

        builder.Property(assignment => assignment.ParkingSpaceId)
            .HasColumnName("parking_space_id")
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
            .HasDatabaseName("ix_contract_parking_assignments_contract_period");

        builder.HasIndex(assignment => new
            {
                assignment.BuildingId,
                assignment.ParkingSpaceId,
                assignment.ValidFrom
            })
            .HasDatabaseName("ix_contract_parking_assignments_asset_period");

        builder.HasIndex(assignment => new
            {
                assignment.BuildingId,
                assignment.ContractId,
                assignment.ParkingSpaceId
            })
            .IsUnique()
            .HasFilter("valid_to IS NULL")
            .HasDatabaseName("uq_contract_parking_assignments_open_contract_asset");

        builder.HasOne(assignment => assignment.Contract)
            .WithMany(contract => contract.ParkingAssignments)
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
            .HasConstraintName("fk_contract_parking_assignments_contract_building");

        builder.HasOne(assignment => assignment.ParkingSpace)
            .WithMany(asset => asset.ParkingAssignments)
            .HasForeignKey(assignment => new
            {
                assignment.ParkingSpaceId,
                assignment.BuildingId
            })
            .HasPrincipalKey(asset => new
            {
                asset.Id,
                asset.BuildingId
            })
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_contract_parking_assignments_parking_building");
    }
}
