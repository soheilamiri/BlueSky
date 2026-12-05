namespace BlueSky.Api.Domain.Identity;

public sealed class User
{
    public Guid Id { get; set; }

    public string Email { get; set; } = null!;

    public DateTimeOffset? EmailVerifiedAt { get; set; }

    public string Status { get; set; } = null!;

    public DateTimeOffset CreatedAt { get; set; }
}
