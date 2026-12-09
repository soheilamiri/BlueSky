# BlueSky Backend Container Setup

## 1. Purpose

This document describes how to prepare and verify the BlueSky backend development container.

The backend uses the official .NET SDK 10 image:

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

| Tool | Purpose | Verified status |
|---|---|---|
| .NET SDK | Build, run and manage .NET projects | 10.0.404 |
| ASP.NET Core runtime | Run the API | 10.0.15 |
| MSBuild | Build engine used by .NET | Included with SDK |
| NuGet | Restore and manage .NET packages | Included with SDK |
| Bash | Container shell | Installed |
| curl | HTTP endpoint testing | Installed |
| wget | Download utility | Installed |
| Git | Source control utility | Installed; prefer host Git operations |

No .NET workloads are installed. No workloads are required for the current ASP.NET Core API.

## 4. Current application NuGet dependencies

These are project dependencies, not operating-system tools.

| Package | Version | Purpose |
|---|---:|---|
| Microsoft.AspNetCore.OpenApi | 10.0.15 | Generate the OpenAPI document |
| Npgsql.EntityFrameworkCore.PostgreSQL | 10.0.4 | PostgreSQL provider for Entity Framework Core |

The resolved Entity Framework Core runtime packages are version 10.0.15.

Inspect dependencies from inside the backend container:

```bash
cd /workspace/backend/BlueSky.Api
dotnet list package
dotnet list package --include-transitive
```

## 5. Prepare the EF Core command-line tool

Use a repository-local .NET tool manifest. This records the EF Core CLI version in the repository instead of installing a machine-wide global tool.

The manifest is stored at the repository root:

`/workspace/dotnet-tools.json`

Run inside the backend container from the repository root:

```bash
cd /workspace

# Create the root-level manifest only if it does not already exist.
if [ ! -f dotnet-tools.json ]; then
    dotnet new tool-manifest
fi

# Install dotnet-ef only if it is not already in the local manifest.
if ! dotnet tool list --local | grep -q 'dotnet-ef'; then
    dotnet tool install dotnet-ef --version 10.0.15
fi

dotnet tool restore
```

Verify the tool:

```bash
cd /workspace
dotnet tool list
dotnet ef --version
```

Expected EF Core CLI version: `10.0.15`.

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

The current Compose configuration maps host port 8080 to container port 8080. Keep this command running while testing the API.

From a separate Ubuntu host terminal, verify the liveness endpoint:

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

- Use `dotnet-ef` as a local .NET tool when working with EF Core migrations.
- Use the existing `curl` installation for HTTP checks.
- Add a test framework and test SDK when the backend test project is introduced.
- Add operating-system packages only when a specific implementation or build step requires them.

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
- The repository-root `dotnet-tools.json` manifest is committed.
- The local `dotnet-ef` tool is installed and verified at version 10.0.15.

## 11. One-command backend preparation

Run this single command from the Ubuntu host in the BlueSky repository directory. It enters the running backend container, creates the root-level local tool manifest if needed, installs `dotnet-ef` 10.0.15 if it is missing, restores local tools and NuGet packages, builds the API, and prints the EF Core CLI version.

```bash
docker exec -it bluesky_backend bash -lc 'set -e
cd /workspace
if [ ! -f dotnet-tools.json ]; then
    dotnet new tool-manifest
fi
if ! dotnet tool list --local | grep -q "dotnet-ef"; then
    dotnet tool install dotnet-ef --version 10.0.15
fi
dotnet tool restore
dotnet ef --version
cd /workspace/backend/BlueSky.Api
dotnet restore
dotnet build'
```

This command assumes the `bluesky_backend` container is already running. It does not start PostgreSQL or the API process. If the command fails, stop at the first error and investigate it before continuing.


## 12. Automated backend test project

The xUnit test project is located at:

`/workspace/backend/BlueSky.Api.Tests`

It targets .NET 10 and references the API project. Restore and run it inside the backend container from the repository root:

```bash
cd /workspace
dotnet restore backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj
dotnet test backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj --no-restore --logger "console;verbosity=normal"
```

Collect code coverage when needed:

```bash
dotnet test backend/BlueSky.Api.Tests/BlueSky.Api.Tests.csproj --collect:"XPlat Code Coverage"
```

The initial test project contains a controllable `TimeProvider` implementation and three test-runner smoke tests. These validate test infrastructure only; they do not prove contract lifecycle behaviour.

See:
- `docs/development/backend-testing-framework.md` for framework layers, package versions, execution commands and database safety.
- `docs/development/contract-lifecycle-test-plan.md` for the permanent contract lifecycle scenario catalogue.

Do not run PostgreSQL integration scenarios against the persistent development database. A dedicated test database or disposable PostgreSQL instance must be selected before those scenarios are implemented.


## 13. Preferred remote test execution from Windows

For normal automated backend test runs, use the Windows PowerShell runner rather than entering the container manually:

```powershell
.\tools\ContractTests\test-contract-backend.ps1
```

The runner connects to the Ubuntu Docker host over SSH, executes the xUnit project in `bluesky_backend`, validates the test summary, and saves a timestamped log on the Windows workstation in:

`tools/ContractTests/results/`

The direct `dotnet test` command documented in section 12 remains useful for troubleshooting inside the container. The PowerShell runner is the standard repeatable execution path and should be used when recording test evidence.

Use the layer-specific naming convention for each module test suite. Contract test runners and result logs are named:
- `test-contract-SQL` — PostgreSQL/schema tests.
- `test-contract-API` — HTTP/API tests.
- `test-contract-backend` — domain and service tests.

The backend runner currently implemented is `tools/ContractTests/test-contract-backend.ps1`. SQL and API runners will be added when those test harnesses are implemented.
