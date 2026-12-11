namespace BlueSky.Api.Contracts;

/// <summary>
/// Stable, machine-readable error response shared by the versioned HTTP API.
/// </summary>
public sealed record ApiErrorResponse(string Error, string Message);
