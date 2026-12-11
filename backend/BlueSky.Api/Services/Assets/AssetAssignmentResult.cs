using BlueSky.Api.Contracts.Assets;

namespace BlueSky.Api.Services.Assets;

public sealed record AssetAssignmentResult(
    AssetAssignmentResponse? Assignment,
    string? ErrorCode,
    string? ErrorMessage)
{
    public bool Succeeded => Assignment is not null;

    public static AssetAssignmentResult Success(AssetAssignmentResponse assignment)
        => new(assignment, null, null);

    public static AssetAssignmentResult Failure(string code, string message)
        => new(null, code, message);
}
