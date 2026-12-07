using BlueSky.Api.Domain.Identity;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace BlueSky.Api.Data.Configurations;

public sealed class UserExternalIdentityConfiguration
    : IEntityTypeConfiguration<UserExternalIdentity>
{
    public void Configure(EntityTypeBuilder<UserExternalIdentity> builder)
    {
        builder.ToTable("user_external_identities", "public");

        builder.HasKey(identity => identity.Id);

        builder.Property(identity => identity.Id)
            .HasColumnName("id")
            .HasColumnType("uuid")
            .HasDefaultValueSql("gen_random_uuid()")
            .ValueGeneratedOnAdd();

        builder.Property(identity => identity.UserId)
            .HasColumnName("user_id")
            .HasColumnType("uuid")
            .IsRequired();

        builder.Property(identity => identity.Issuer)
            .HasColumnName("issuer")
            .HasColumnType("text")
            .IsRequired();

        builder.Property(identity => identity.Subject)
            .HasColumnName("subject")
            .HasColumnType("text")
            .IsRequired();

        builder.Property(identity => identity.CreatedAt)
            .HasColumnName("created_at")
            .HasColumnType("timestamp with time zone")
            .HasDefaultValueSql("now()")
            .ValueGeneratedOnAdd();

        // The case-sensitive unique index is managed by SQL migration 004.
        // Its explicit C collation must remain defined in SQL.
        builder.HasIndex(identity => new { identity.Issuer, identity.Subject })
            .IsUnique()
            .HasDatabaseName("uq_user_external_identities_issuer_subject");

        builder.HasIndex(identity => identity.UserId)
            .HasDatabaseName("ix_user_external_identities_user_id");

        builder.HasOne(identity => identity.User)
            .WithMany()
            .HasForeignKey(identity => identity.UserId)
            .OnDelete(DeleteBehavior.Restrict)
            .HasConstraintName("fk_user_external_identities_user");
    }
}
