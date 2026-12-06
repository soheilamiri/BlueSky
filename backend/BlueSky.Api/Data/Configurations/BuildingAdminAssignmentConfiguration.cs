using BlueSky.Api.Domain.Buildings;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class BuildingAdminAssignmentConfiguration
    : IEntityTypeConfiguration<BuildingAdminAssignment>
{
    public void Configure(EntityTypeBuilder<BuildingAdminAssignment> builder)
    {
        builder.ToTable("building_admin_assignments", "public");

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

        builder.Property(assignment => assignment.UserId)
            .HasColumnName("user_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(assignment => assignment.EffectiveFrom)
            .HasColumnName("effective_from")
            .HasColumnType("timestamp with time zone")
            .IsRequired();

        builder.Property(assignment => assignment.EffectiveTo)
            .HasColumnName("effective_to")
            .HasColumnType("timestamp with time zone");

        builder.Property(assignment => assignment.CreatedAt)
            .HasColumnName("created_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        builder.HasIndex(assignment => assignment.UserId);

        builder.HasOne(assignment => assignment.Building)
            .WithMany()
            .HasForeignKey(assignment => assignment.BuildingId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_building_admin_assignments_building");

        builder.HasOne(assignment => assignment.User)
            .WithMany()
            .HasForeignKey(assignment => assignment.UserId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_building_admin_assignments_user");
    }
}