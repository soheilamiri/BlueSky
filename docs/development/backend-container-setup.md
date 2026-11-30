# BlueSky Backend Container Setup

## 1. Purpose

This document describes how to prepare and verify the BlueSky backend development container.

The backend runs in a Docker container based on the official .NET SDK 10 image:

`mcr.microsoft.com/dotnet/sdk:10.0`

The PostgreSQL database runs in a separate container. Do not install the PostgreSQL server in the backend container.

## 2. Container responsibilities

The backend container is used to:

- Restore NuGet dependencies.
- Build and run the ASP.NET Core API.
- Run EF Core command-line operations.
- Run backend tests when the test project is added.

Use the Ubuntu host for Docker Compose and normal Git operations. Use the PostgreSQL container for PostgreSQL administration with `psql`.

## 3. Existing base tools

The current backend image provides the following tools:

| Tool | Purpose | Status in the current environment |
|---|---|---|
| .NET SDK | Build, run and manage .NET projects | Installed: 10.0.404 |
| ASP.NET Core runtime | Run the API | Installed: 10.0.15 |
| MSBuild | Build engine used by .NET | Included with SDK |
| NuGet | Restore and manage .NET packages | Included with SDK |
| Bash | Container shell | Installed |
| curl | HTTP endpoint testing | Installed |
| wget | Download utility | Installed |
| Git | Source control utility | Installed; prefer host Git operations |

No .NET workloads are currently installed. No workloads are required for the current ASP.NET Core API.

## 4. Current application NuGet dependencies

These are project dependencies, not operating-system tools.

| Package | Version | Purpose |
|---|---:|---|
| Microsoft.AspNetCore.OpenApi | 10.0.15 | Generate the OpenAPI document |
| Npgsql.EntityFrameworkCore.PostgreSQL | 10.0.4 | PostgreSQL provider for Entity Framework Core |

The resolved Entity Framework Core runtime packages are version 10.0.15.

To inspect dependencies:

```bash
cd /workspace/backend/BlueSky.Api
dotnet list package
dotnet list package --include-transitive
```

## 5. Prepare the EF Core command-line tool

Use a repository-local .NET tool manifest. This pins the EF Core CLI version for the repository rather than installing a machine-wide global tool.

Run these commands inside the backend container, from the repository root:

```bash
cd /workspace
dotnet new tool-manifest
dotnet tool install dotnet-ef --version 10.0.15
```

Run `dotnet new tool-manifest` only when the repository does not already contain `.config/dotnet-tools.json`. If the manifest already exists, do not overwrite it; inspect it and install the tool into the existing manifest if necessary.

Verify the tool:

```bash
dotnet tool list
dotnet ef --version
```

Expected EF Core CLI version:

```text
10.0.15
```

When a developer clones the repository or enters a fresh container, restore the tools recorded in the manifest:

```bash
cd /workspace
dotnet tool restore
```

## 6. Build and run the API

From inside the backend container:

```bash
cd /workspace/backend/BlueSky.Api
dotnet restore
dotnet build
```

Run the API on the configured container HTTP port:

```bash
ASPNETCORE_ENVIRONMENT=Development dotnet run --no-launch-profile
```

The current Compose configuration maps host port 8080 to container port 8080.

From the Ubuntu host, verify the liveness endpoint:

```bash
curl -i http://localhost:8080/health/live
```

Expected response: HTTP 200 with a JSON body containing `"status":"Healthy"`.

The OpenAPI document is available in Development:

```bash
curl -i http://localhost:8080/openapi/v1.json
```

## 7. Tools intentionally kept outside the backend container

| Tool or service | Where it belongs | Reason |
|---|---|---|
| Docker CLI and Docker Compose | Ubuntu host | Manage containers and services |
| Normal Git workflow | Ubuntu host | Keep source-control operations outside the application container |
| PostgreSQL server | PostgreSQL container | Keep the database as a separate service |
| `psql` | PostgreSQL container | Database administration and SQL execution |
| Node.js and npm | Frontend development environment | React and TypeScript tooling |

Do not install `psql`, PostgreSQL server, Node.js, or frontend tooling in the backend container for the current MVP1 setup.

## 8. Install tools only when required

- Install `dotnet-ef` as a local .NET tool when working with EF Core migrations.
- Use the existing `curl` installation for HTTP checks.
- Add a test framework and test SDK when the backend test project is introduced.
- Add other operating-system packages only when a specific implementation or build step requires them.

Before adding a dependency, document its purpose and pin its version where practical.

## 9. Environment verification commands

Run these commands inside the backend container:

```bash
dotnet --info
dotnet workload list
command -v bash
command -v curl
command -v wget
command -v git
cd /workspace/backend/BlueSky.Api
dotnet list package --include-transitive
dotnet build
```

Run these commands from the repository root to verify local .NET tools:

```bash
cd /workspace
dotnet tool list
dotnet ef --version
```

## 10. Current setup status

Last verified:

- .NET SDK 10.0.404 and ASP.NET Core runtime 10.0.15 are available.
- The API project targets .NET 10.
- OpenAPI package 10.0.15 is installed.
- PostgreSQL EF Core provider 10.0.4 is installed.
- EF Core runtime dependencies resolve to 10.0.15.
- `bash`, `curl`, `wget`, and `git` are available in the backend container.
- `psql` is not installed in the backend container; this is intentional.
- The API build has succeeded.
- The liveness endpoint and OpenAPI endpoint have returned HTTP 200.

The local `dotnet-ef` tool installation is a setup step described above; do not consider it installed until `dotnet tool list` and `dotnet ef --version` have been verified.
