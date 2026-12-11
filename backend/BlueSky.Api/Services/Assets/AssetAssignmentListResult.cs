using BlueSky.Api.Contracts.Assets;

namespace BlueSky.Api.Services.Assets;

public sealed record AssetAssignmentListResult(
    IReadOnlyList<AssetAssignmentResponse>? Assignments,
    string? ErrorCode,
    string? ErrorMessage)
{
    public bool Succeeded => Assignments is not null;

    public static AssetAssignmentListResult Success(
        IReadOnlyList<AssetAssignmentResponse> assignments)
        => new(assignments, null, null);

    public static AssetAssignmentListResult Failure(string code, string message)
        => new(null, code, message);
}
