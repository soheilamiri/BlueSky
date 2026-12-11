using BlueSky.Api.Domain.Assets;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class AssetStatusHistoryConfiguration
    : IEntityTypeConfiguration<AssetStatusHistory>
{
    public void Configure(EntityTypeBuilder<AssetStatusHistory> builder)
    {
        builder.ToTable("asset_status_history", "public");

        builder.HasKey(history => history.Id);

        builder.Property(history => history.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(history => history.BuildingId)
            .HasColumnName("building_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(history => history.AssetId)
            .HasColumnName("asset_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(history => history.PreviousStatus)
            .HasColumnName("previous_status")
            .HasMaxLength(30)
            .IsRequired();

        builder.Property(history => history.NewStatus)
            .HasColumnName("new_status")
            .HasMaxLength(30)
            .IsRequired();

        builder.Property(history => history.ChangedByUserId)
            .HasColumnName("changed_by_user_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(history => history.ChangedAt)
            .HasColumnName("changed_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        builder.HasIndex(history => new
            {
                history.BuildingId,
                history.AssetId,
                history.ChangedAt,
                history.Id
            })
            .IsDescending(false, false, true, true)
            .HasDatabaseName("ix_asset_status_history_asset_changed_at");

        builder.HasOne<Asset>()
            .WithMany()
            .HasForeignKey(history => new
            {
                history.AssetId,
                history.BuildingId
            })
            .HasPrincipalKey(asset => new
            {
                asset.Id,
                asset.BuildingId
            })
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_asset_status_history_asset_building");

        builder.HasOne<BlueSky.Api.Domain.Identity.User>()
            .WithMany()
            .HasForeignKey(history => history.ChangedByUserId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_asset_status_history_actor");
    }
}
