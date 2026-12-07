namespace BlueSky.Api.Domain.Identity;

public sealed class UserExternalIdentity
{
    public Guid Id { get; set; }

    public Guid UserId { get; set; }

    public string Issuer { get; set; } = null!;

    public string Subject { get; set; } = null!;

    public DateTimeOffset CreatedAt { get; set; }

    public User User { get; set; } = null!;
}
