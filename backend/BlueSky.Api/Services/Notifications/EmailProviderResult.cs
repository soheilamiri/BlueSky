namespace BlueSky.Api.Services.Notifications;

public sealed record EmailProviderResult(bool Accepted, string? ErrorCode)
{
    public static EmailProviderResult Success() => new(true, null);
    public static EmailProviderResult Rejected(string code) => new(false, code);
}
