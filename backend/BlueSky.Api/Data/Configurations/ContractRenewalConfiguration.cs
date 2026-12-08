using BlueSky.Api.Domain.Contracts;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class ContractRenewalConfiguration
    : IEntityTypeConfiguration<ContractRenewal>
{
    public void Configure(EntityTypeBuilder<ContractRenewal> builder)
    {
        builder.ToTable("contract_renewal_history", "public");

        builder.HasKey(renewal => renewal.Id);

        builder.Property(renewal => renewal.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(renewal => renewal.ContractRecordId)
            .HasColumnName("contract_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(renewal => renewal.PreviousValidTo)
            .HasColumnName("previous_valid_to")
            .HasColumnType("date")
            .IsRequired();

        builder.Property(renewal => renewal.NewValidTo)
            .HasColumnName("new_valid_to")
            .HasColumnType("date")
            .IsRequired();

        builder.Property(renewal => renewal.RenewedAt)
            .HasColumnName("renewed_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        builder.Property(renewal => renewal.RenewedByUserId)
            .HasColumnName("renewed_by_user_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.HasIndex(renewal => renewal.ContractRecordId)
            .HasDatabaseName("ix_contract_renewal_history_contract_id");

        builder.HasIndex(renewal => renewal.RenewedByUserId)
            .HasDatabaseName("ix_contract_renewal_history_renewed_by_user_id");

        builder.HasOne(renewal => renewal.Contract)
            .WithMany(contract => contract.Renewals)
            .HasForeignKey(renewal => renewal.ContractRecordId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_contract_renewal_history_contract");

        builder.HasOne(renewal => renewal.RenewedByUser)
            .WithMany()
            .HasForeignKey(renewal => renewal.RenewedByUserId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_contract_renewal_history_renewed_by_user");
    }
}
