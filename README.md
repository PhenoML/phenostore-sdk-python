# phenostore-sdk-python

Python SDK for [Phenostore](https://phenoml.com), a FHIR-compatible data store by PhenoML Inc.
Requires Python 3.11 or later.

This follows the [Go SDK](https://github.com/PhenoML/phenostore-sdk-go) design: a generated OpenAPI client and models, wrapped with OAuth2 authentication, convenience methods, and FHIR error helpers.

## Installation

Install a published release from PyPI:

```sh
pip install phenostore-sdk-python
```

Or install from a checkout:

```sh
pip install .
```

Import the SDK as `phenostore`.

## Python runtime support

We support CPython feature versions that still receive upstream bug fixes or security fixes, currently Python 3.11–3.15. CI tests every supported version. New stable versions are added after compatibility checks, and the supported range is reviewed when Python releases a new feature version or an existing version reaches end of life. See the [upstream support schedule](https://devguide.python.org/versions/).

Support for a version may be removed after upstream end of life, with advance notice and an explicit release-note entry. Python 3.11 remains supported until at least its upstream end of life in October 2027. Runtime requirements are declared in `requires-python`; we do not impose an upper version bound without a known incompatibility.

## Usage

```python
from phenostore import Client, OperationOutcomeError, is_not_found

with Client(
    "https://api.phenostore.example.com",
    "your-client-id",
    "your-client-secret",
    "my-tenant",
    "my-store",
) as client:
    try:
        patient = client.read_resource("Patient", "pat-123")
        print(patient)
    except OperationOutcomeError as error:
        if is_not_found(error):
            print("not found")
        else:
            raise

    created = client.create_resource(
        "Observation",
        {
            "resourceType": "Observation",
            "status": "final",
            "code": {"text": "Blood pressure"},
            "subject": {"reference": "Patient/pat-123"},
        },
    )
```

FHIR resources and bundles are plain dictionaries. Unknown fields and extensions are preserved; the wrapper does not validate resources against a FHIR model. Use `client.tenant` and `client.store` to access the configured tenant and store.

| Method | Behavior |
| --- | --- |
| `read_resource(resource_type, id)` | Read a resource |
| `create_resource(resource_type, body, *, if_none_exist=None)` | Create, including conditional create (200 or 201) |
| `update_resource(resource_type, id, body, *, if_match=None)` | Update or upsert (200 or 201) |
| `delete_resource(resource_type, id)` | Delete; returns `None` |
| `search_resources(resource_type, params=None)` | Search with arbitrary FHIR query parameters |
| `process_bundle(bundle)` | Execute a transaction or batch bundle |

```python
results = client.search_resources(
    "Observation",
    {
        "subject:Patient.name": "Smith",
        "date": ["ge2026-01-01", "lt2027-01-01"],
        "_include": ["Observation:subject", "Observation:encounter"],
        "_count": 50,
    },
)
# A sequence of (name, value) pairs also supports repeated parameters.
client.update_resource("Patient", "pat-123", patient, if_match='W/"1"')
client.create_resource("Patient", patient, if_none_exist="identifier=https://example.com|123")
```

There is no automatic pagination; use the returned Bundle links/cursors in subsequent searches.

## Asynchronous usage

`AsyncClient` has the same six convenience methods, all awaitable:

```python
from phenostore import AsyncClient


async def read_patient():
    async with AsyncClient(base_url, client_id, client_secret, tenant, store) as client:
        return await client.read_resource("Patient", "pat-123")
```

Use a synchronous client in a `with` block (or call `close()`), and an asynchronous client in an `async with` block (or await `aclose()`). Keep an async client within one event loop.

## Authentication and HTTP configuration

OAuth2 client credentials are sent in a form body to `<base_url>/oauth/token`, matching the Go SDK. Tokens are acquired lazily, reused, and refreshed shortly before expiry. Concurrent calls share token refresh within each execution mode. Token failures raise `AuthenticationError`; requests are not retried automatically.

Both clients accept `scopes=[...]`, `timeout=30.0` (seconds or `httpx.Timeout`), `verify=True` (or an `ssl.SSLContext` for custom TLS), and `transport=...` (an HTTPX sync or async transport). These settings apply to token exchange and API calls. Redirects are disabled. A base URL may contain a path prefix.

## Errors

Convenience methods raise `OperationOutcomeError` for non-2xx API responses, including non-JSON error bodies. It exposes `status_code`, raw `body` bytes, parsed `outcome` when available, and the original HTTPX `response` with headers. Its message includes the first FHIR issue when present. `is_not_found`, `is_gone`, `is_conflict` (HTTP 412), and `is_forbidden` classify the first `OperationOutcomeError` encountered, including through chained exception wrappers. Earlier API failures in its history do not affect that classification.

Invalid JSON/object responses raise `InvalidResponseError`. HTTPX connection and timeout exceptions propagate unchanged.

## Full generated API

Use `client.inner` with generated endpoint functions for patch, history, bulk, validation, `$docref`, metadata, and system endpoints. This retains automatic authentication and HTTP configuration. Use sync functions with `Client.inner` and async functions with `AsyncClient.inner`.

```python
from phenostore.gen.api.fhir import get_resource_history
from phenostore.gen.models import ResourceType

response = get_resource_history.sync_detailed(
    client.tenant,
    client.store,
    ResourceType.PATIENT,
    "pat-123",
    client=client.inner,
)
print(response.status_code, response.headers, response.parsed)
```

Each endpoint provides `sync`, `sync_detailed`, `asyncio`, and `asyncio_detailed` variants where applicable. Detailed responses expose status, headers, raw bytes, and typed models. Models support `from_dict()` and `to_dict()`.

Generated functions follow the generator's error semantics: documented error responses are returned as parsed models, undocumented statuses raise `phenostore.gen.errors.UnexpectedStatus`, and malformed modeled responses may raise parsing errors. The convenience error helpers apply to convenience methods. Health, token, and SMART endpoints can also use a standalone `phenostore.gen.Client` without automatic authentication.

## Development and generation

Install [uv](https://docs.astral.sh/uv/) and run:

```sh
make install
make generate
make test lint check-generated build
```

`api/openapi.yaml` was initially imported verbatim from the Go SDK at commit `dc11a82650f4e75dbbd3f7e8cdc292193e3056c8` (the upstream API contract). Subsequent updates arrive through the regeneration workflow. Do not edit it here; change the Phenostore API upstream. `phenostore/gen/` is generated with [openapi-python-client](https://github.com/openapi-generators/openapi-python-client); never edit generated files by hand.

Generator dependencies are pinned separately in `tools/pyproject.toml` and `tools/uv.lock` and are not runtime dependencies. The generator temporarily removes duplicate request-body encodings for identical schemas to work around a multi-media-type bug in 0.29.1, retaining the first media type (FHIR JSON). It never changes the imported spec. Formatting is isolated from local settings. `make check-generated` regenerates in a temporary directory and compares every generated file without changing the checkout.

CI tests Python 3.11–3.15, checks formatting/types and regeneration, and builds a wheel and source distribution. CI and regeneration use the pinned `astral-sh/setup-uv` action to install a specific uv version and cache dependencies using both lockfiles, with separate caches for each Python version. The regeneration workflow accepts the same `spec-updated` repository dispatch payload as the Go SDK (`spec_b64`, `spec_sha`) and opens a PR after validation. Configure the upstream dispatcher to include this repository to enable automatic spec updates. A manual workflow run regenerates from the committed spec. Approve pending PR workflows for PRs opened with `GITHUB_TOKEN` or dispatch CI manually on the PR branch.

SDK runtime dependencies live in `[project.dependencies]`; development tools live in `[dependency-groups].dev` and are not installed by SDK consumers. Dependabot groups root Python dependency updates together monthly, with a 14-day cooldown. Grouped GitHub Actions updates also run monthly, with a 30-day cooldown. Generator dependencies are maintained separately under `tools/`, without package-name lists in the Dependabot configuration. Security updates are grouped separately for the root and generator projects. The audit workflow also runs `uv audit --locked` on both projects weekly, on lockfile PRs and on demand.

As in the Go SDK, routine generator upgrades use a monthly/manual **Update SDK generator** workflow instead of dependency-only Dependabot PRs. It runs `make update-generator` on Python 3.11 to upgrade and pin the generator and formatter, regenerate the SDK, and run `make test lint check-generated build` before opening a maintenance PR. An existing maintenance PR prevents duplicates; compatibility failures stop the workflow without opening a PR. Review generated API changes and check the full Python matrix before merging.

Generator 0.30 switched to `httpx2`. The wrapper, authentication and exceptions use `httpx`, so `latest` selects the newest compatible generator below 0.30. Run `make update-generator` for this default, or `make update-generator GENERATOR_VERSION=0.29.1` for a specific generator release and the latest formatter. Both commands retain exact tooling pins and the Python 3.11 minimum, regenerate, and run the full validation. In the manual workflow, set the optional `version` input to a release number or leave it as `latest`; scheduled runs always select `latest`. For example:

```sh
gh workflow run update-generator.yml --ref main -f version=0.29.1
```

Commit the tooling manifest, lockfile, and generated changes together. Dependabot generator security PRs remain enabled and need the same regeneration and validation before merging.

If compatibility checks fail, Claude may adapt the handwritten wrapper,
tests, examples and README. All checks must pass again before publication.

The [shared actions](https://github.com/PhenoML/sdk-shared-actions#phenostore-sdk-automation)
maintain one regeneration PR on `sdk/regenerate`. An upstream dispatch closes
an obsolete PR when the SDK and spec match `main`. A manual run uses the
committed spec and cannot replace a pending regeneration PR.

Spec-only updates keep the bundled contract current with a `chore:` title.
Tooling-only upgrades also use `chore:`. For SDK changes, Sonnet proposes a
Conventional Commit title, summary, changelog and any required migration steps.
Publication checks that the staged tree still matches the validated changes.
Invalid metadata opens a new draft with a provisional `chore:` title. Updates
preserve the existing PR's review status.

Review the title before squash merging. While the SDK is below 1.0,
`feat:` and `fix:` trigger patch releases and `feat!:` triggers a minor
release. Use `ci:` or `chore:` for workflow changes. Approve pending CI
workflows or dispatch CI on the PR branch before merging.

Claude uses Anthropic workload identity federation. On `refs/heads/main`,
authorize `generate.yml` for `repository_dispatch` and `workflow_dispatch`,
and `update-generator.yml` for `schedule` and `workflow_dispatch`. The caller
supplies its repository-specific federation rule ID. The shared actions
supply the organization, workspace and service account IDs. Enable debug
logging for Claude diagnostics and start a fresh run after workflow changes.

Use audience `https://api.anthropic.com`, scope `workspace:developer` and
subject `repo:PhenoML/phenostore-sdk-python:ref:refs/heads/main` when
[configuring federation](https://platform.claude.com/docs/en/manage-claude/wif-providers/github-actions).
Git operations use the built-in `GITHUB_TOKEN`.

## Releases and PyPI publishing

Release Please prepares version/changelog PRs after conventional commits reach `main`. Merging a release PR creates a GitHub release and starts package publication in the same `release-please.yml` workflow. Ordinary pushes that do not create a release do not publish a package.

The build job checks out the exact released commit, verifies that the package versions match the release, runs the tests/lint/generation checks, and builds the wheel and source distribution. It installs and smoke tests both distributions in isolated environments before handing them to a separate publish job. Only the publish job can request an OIDC token; it runs in the `pypi` GitHub environment and uploads with `uv publish --trusted-publishing always`. No stored PyPI API token is required.

The PyPI Trusted Publisher must identify owner `PhenoML`, repository `phenostore-sdk-python`, workflow filename `release-please.yml`, and environment `pypi`. For the first upload, configure a pending publisher for project `phenostore-sdk-python`. GitHub creates the referenced environment on first use if it does not already exist.

If an upload fails, re-run the failed jobs in that workflow run. The publisher checks PyPI for files already uploaded, allowing a partially completed upload to be retried. Re-running the entire workflow may not publish because Release Please only signals a newly created release once.

## License

[MIT](LICENSE)
