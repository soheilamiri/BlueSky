using BlueSky.Api.Domain.Assets;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class AssetConfiguration : IEntityTypeConfiguration<Asset>
{
    public void Configure(EntityTypeBuilder<Asset> builder)
    {
        builder.ToTable("assets", "public");

        builder.HasKey(asset => asset.Id);

        builder.HasAlternateKey(asset => new { asset.Id, asset.BuildingId })
            .HasName("uq_assets_id_building");

        builder.Property(asset => asset.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(asset => asset.BuildingId)
            .HasColumnName("building_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(asset => asset.AssetCode)
            .HasColumnName("asset_code")
            .HasMaxLength(50)
            .IsRequired();

        builder.Property(asset => asset.NormalizedAssetCode)
            .HasColumnName("normalized_asset_code")
            .HasMaxLength(50)
            .IsRequired();

        builder.Property(asset => asset.Name)
            .HasColumnName("name")
            .HasMaxLength(150)
            .IsRequired();

        builder.Property(asset => asset.AssetType)
            .HasColumnName("asset_type")
            .HasMaxLength(30)
            .IsRequired();

        builder.Property(asset => asset.Category)
            .HasColumnName("category")
            .HasMaxLength(30)
            .IsRequired();

        builder.Property(asset => asset.Description)
            .HasColumnName("description")
            .HasColumnType("text");

        builder.Property(asset => asset.Status)
            .HasColumnName("status")
            .HasMaxLength(30)
            .HasDefaultValue("Active")
            .IsRequired();

        builder.Property(asset => asset.CreatedAt)
            .HasColumnName("created_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        builder.Property(asset => asset.UpdatedAt)
            .HasColumnName("updated_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        builder.HasIndex(asset => new
            {
                asset.BuildingId,
                asset.NormalizedAssetCode
            })
            .IsUnique()
            .HasDatabaseName("uq_assets_building_normalized_asset_code");

        builder.HasIndex(asset => new
            {
                asset.BuildingId,
                asset.Category,
                asset.Status
            })
            .HasDatabaseName("ix_assets_building_category_status");

        builder.HasIndex(asset => new
            {
                asset.BuildingId,
                asset.AssetType
            })
            .HasDatabaseName("ix_assets_building_type");

        builder.HasOne(asset => asset.Building)
            .WithMany()
            .HasForeignKey(asset => asset.BuildingId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_assets_building");
    }
}
