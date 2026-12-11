using BlueSky.Api.Domain.Notifications;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class NotificationOutboxConfiguration : IEntityTypeConfiguration<NotificationOutbox>
{
    public void Configure(EntityTypeBuilder<NotificationOutbox> builder)
    {
        builder.ToTable("notification_outbox", "public");
        builder.HasKey(item => item.Id);
        builder.Property(item => item.Id).HasColumnName("id").HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()");
        builder.Property(item => item.NotificationType).HasColumnName("notification_type").HasMaxLength(60).IsRequired();
        builder.Property(item => item.BuildingId).HasColumnName("building_id").HasColumnType("uuid").IsRequired();
        builder.Property(item => item.ContractId).HasColumnName("contract_id").HasColumnType("uuid").IsRequired();
        builder.Property(item => item.RecipientUserId).HasColumnName("recipient_user_id").HasColumnType("uuid").IsRequired();
        builder.Property(item => item.RecipientEmail).HasColumnName("recipient_email").HasMaxLength(320).IsRequired();
        builder.Property(item => item.ContractExpiryDate).HasColumnName("contract_expiry_date").HasColumnType("date").IsRequired();
        builder.Property(item => item.DaysBeforeExpiry).HasColumnName("days_before_expiry").IsRequired();
        builder.Property(item => item.Status).HasColumnName("status").HasMaxLength(20).HasDefaultValue("Pending").IsRequired();
        builder.Property(item => item.AttemptCount).HasColumnName("attempt_count").HasDefaultValue(0).IsRequired();
        builder.Property(item => item.FirstAttemptAt).HasColumnName("first_attempt_at").HasColumnType("timestamp with time zone");
        builder.Property(item => item.NextAttemptAt).HasColumnName("next_attempt_at").HasColumnType("timestamp with time zone").IsRequired();
        builder.Property(item => item.LockedUntil).HasColumnName("locked_until").HasColumnType("timestamp with time zone");
        builder.Property(item => item.LeaseToken).HasColumnName("lease_token").HasColumnType("uuid");
        builder.Property(item => item.ProviderAcceptedAt).HasColumnName("provider_accepted_at").HasColumnType("timestamp with time zone");
        builder.Property(item => item.LastError).HasColumnName("last_error").HasColumnType("text");
        builder.Property(item => item.CreatedAt).HasColumnName("created_at").HasColumnType("timestamp with time zone").HasDefaultValueSql("now()");
        builder.Property(item => item.UpdatedAt).HasColumnName("updated_at").HasColumnType("timestamp with time zone").HasDefaultValueSql("now()");
        builder.HasIndex(item => new { item.Status, item.NextAttemptAt }).HasDatabaseName("ix_notification_outbox_due");
        builder.HasIndex(item => new { item.ContractId, item.RecipientUserId, item.ContractExpiryDate, item.DaysBeforeExpiry })
            .IsUnique().HasDatabaseName("uq_notification_outbox_contract_recipient_expiry_interval");
        builder.HasOne(item => item.Building).WithMany().HasForeignKey(item => item.BuildingId)
            .OnDelete(DeleteBehavior.Restrict).HasConstraintName("fk_notification_outbox_building");
        builder.HasOne(item => item.Contract).WithMany()
            .HasForeignKey(item => new { item.ContractId, item.BuildingId })
            .HasPrincipalKey(contract => new { contract.Id, contract.BuildingId })
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_notification_outbox_contract_building");
        builder.HasOne(item => item.RecipientUser).WithMany().HasForeignKey(item => item.RecipientUserId)
            .OnDelete(DeleteBehavior.Restrict).HasConstraintName("fk_notification_outbox_recipient");
    }
}
