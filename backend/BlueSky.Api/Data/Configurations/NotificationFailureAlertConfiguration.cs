using BlueSky.Api.Domain.Notifications;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class NotificationFailureAlertConfiguration : IEntityTypeConfiguration<NotificationFailureAlert>
{
    public void Configure(EntityTypeBuilder<NotificationFailureAlert> builder)
    {
        builder.ToTable("notification_failure_alerts", "public");
        builder.HasKey(item => item.Id);
        builder.Property(item => item.Id).HasColumnName("id").HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()");
        builder.Property(item => item.NotificationOutboxId).HasColumnName("notification_outbox_id").HasColumnType("uuid").IsRequired();
        builder.Property(item => item.RecipientUserId).HasColumnName("recipient_user_id").HasColumnType("uuid").IsRequired();
        builder.Property(item => item.Title).HasColumnName("title").HasMaxLength(160).IsRequired();
        builder.Property(item => item.Message).HasColumnName("message").HasMaxLength(1000).IsRequired();
        builder.Property(item => item.CreatedAt).HasColumnName("created_at").HasColumnType("timestamp with time zone").HasDefaultValueSql("now()");
        builder.Property(item => item.ReadAt).HasColumnName("read_at").HasColumnType("timestamp with time zone");
        builder.HasIndex(item => item.NotificationOutboxId).IsUnique().HasDatabaseName("uq_notification_failure_alert_outbox");
        builder.HasIndex(item => new { item.RecipientUserId, item.CreatedAt }).HasDatabaseName("ix_notification_failure_alerts_recipient");
        builder.HasOne(item => item.NotificationOutbox).WithMany().HasForeignKey(item => item.NotificationOutboxId)
            .OnDelete(DeleteBehavior.Restrict).HasConstraintName("fk_notification_failure_alert_outbox");
        builder.HasOne(item => item.RecipientUser).WithMany().HasForeignKey(item => item.RecipientUserId)
            .OnDelete(DeleteBehavior.Restrict).HasConstraintName("fk_notification_failure_alert_recipient");
    }
}
