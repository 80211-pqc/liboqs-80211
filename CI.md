# Continuous Integration (CI)

This document aims to provide a accessible yet comprehensive overview of the liboqs CI setup.

## GitHub Actions

liboqs relies on GitHub Actions for almost all of its CI and makes extensive use of [reusable workflows](https://docs.github.com/en/actions/sharing-automations/reusing-workflows).
All workflow files are located in the `.github/workflows` subdirectory.

### Workflows of this repository

liboqs-80211 tests only what 80211-PQC uses: ML-KEM-512, ML-KEM-768, and Kyber768 with matacc.
Both workflows run `scripts/test-80211.sh`, which also works on a local machine.

#### <a name="80211.yml"></a> Tests (`80211.yml`)

This workflow runs on pull requests and on pushes to `main`.
It checks the known answer, NIST ACVP and Wycheproof vectors on x86-64 (gcc and clang) and on AArch64, and repeats them with AddressSanitizer and UndefinedBehaviorSanitizer.

#### <a name="80211-weekly.yml"></a> Weekly tests (`80211-weekly.yml`)

This workflow runs every week and can be started manually.
It runs the constant-time tests and records the speed and the peak memory use.

### Caller workflows of upstream

The workflows that start the upstream tests (`pr.yml`, `push.yml`, `commit-to-main.yml`, `weekly.yml`, `release.yml` and `ci-family-usage-report.yml`) are removed, because they test every algorithm on every platform and trigger other projects of Open Quantum Safe.
Keep them removed when you merge a new upstream release.
After such a merge, start [`platforms.yml`](#platforms.yml) manually to run all platform tests.

### Callable workflows

These workflows are not triggered directly by any GitHub event.
Upstream calls them from its caller workflows.
Users with "write" permissions can also trigger them manually via the GitHub web UI or REST API.

#### <a name="basic.yml"></a> Basic checks (`basic.yml`)

This workflow runs a minimal set of tests that should pass before heavier tests are triggered.

#### <a name="code-coverage.yml"></a> Code coverage tests (`code-coverage.yml`)

This workflow runs code coverage tests and uploads the results to [Coveralls.io](https://coveralls.io/github/open-quantum-safe/liboqs).

#### <a name="run-suites.yml"></a> Test suites on one configuration (`run-suites.yml`)

This workflow builds liboqs for one platform and build configuration and runs the given test suites against it.
The `suites` input lists test suites defined in `tests/conftest.py` (`basic`, `build`, `correctness`, `extensive`, `vectors`, `leaks`, `distbuild`). If `suites` is empty, the job is skipped unless `build_only` is set.

Callers run it once per configuration from a matrix, as [`platform-matrix.yml`](#platform-matrix.yml) does.
The same suites can be run locally, for example `python3 -m pytest tests --suite correctness`.

#### <a name="<platform>.yml"></a> Individual platform tests (`<platform>.yml`)

These workflows contain tests for [supported platforms](PLATFORMS.md) and configurations that need steps beyond building and running a test suite.
Currently, these include
- `android.yml`,
- `apple.yml`,
- `linux.yml`, and
- `zephyr.yml`.

All other platform configurations are listed in [`platform-matrix.yml`](#platform-matrix.yml) and run via [`run-suites.yml`](#run-suites.yml).

#### <a name="platform-matrix.yml"></a> Platform matrix (`platform-matrix.yml`)

This workflow lists every platform and build configuration tested via [`run-suites.yml`](#run-suites.yml), and which [test suites](#run-suites.yml) each runs at each CI stage.
Each row has a `pr` and a `main` column; the `stage` input selects which one is used, and an empty column skips that row at that stage.

To save time, `run-suites.yml` skips the slow MQOM and QR-UOV memory leak tests on pull requests and feature-branch pushes, unless the change touches that algorithm's directory or shared code it depends on (see `scripts/detect_changed_algorithms.sh`).
They always run on pushes to `main`.
FAEST leak tests are always skipped on pull requests and feature-branch pushes, and slow FAEST "s" parameter sets are skipped via `SKIP_ALGS` (see #2658).

#### <a name="platforms.yml"></a> All platform tests (`platforms.yml`)

This workflow calls the [platform matrix](#platform-matrix.yml) and the [platform-specific tests](#<platform>.yml).
Its `stage` input (`pr` or `main`, default `main`) is passed on to the platform matrix.

#### <a name="extended.yml"></a> Extended tests (`extended.yml`)

This workflow calls tests which are either resource intensive or rarely need to be triggered.
Currently, this includes constant-time testing with valgrind and the full suite of NIST Known Answer Tests.

#### <a name="downstream-basic.yml"></a> Basic downstream trigger (`downstream-basic.yml`)

This workflow triggers basic CI for a selection of projects that depend on `liboqs`.
Currently, these include
- [`OQS OpenSSL3 provider`](https://github.com/open-quantum-safe/oqs-provider)
- [`OQS-BoringSSL`](https://github.com/open-quantum-safe/boringssl)
- [`OQS-OpenSSH`](https://github.com/open-quantum-safe/openssh)
- [`OQS Demos`](https://github.com/open-quantum-safe/oqs-demos)
- [`liboqs-cpp`](https://github.com/open-quantum-safe/liboqs-cpp)
- [`liboqs-go`](https://github.com/open-quantum-safe/liboqs-go)
- [`liboqs-python`](https://github.com/open-quantum-safe/liboqs-python)

Callers must include `secrets: inherit` in order for the appropriate access tokens to be passed to this workflow.

#### <a name="downstream-release.yml"></a> Downstream release trigger (`downstream-release.yml`)

This workflow triggers release tests for a selection of projects that depend on `liboqs`.
Currently, this is only the [`OQS OpenSSL3 provider`](https://github.com/open-quantum-safe/oqs-provider).
Callers must include `secrets: inherit` in order for the appropriate access tokens to be passed to this workflow.

#### <a name="scorecard.yml"></a> OpenSSF scorecard analysis (`scorecard.yml`)

This workflow runs the [OpenSSF scorecard](https://github.com/ossf/scorecard) tool.
It is additionally triggered automatically when branch protection rules are changed.
Callers must include `secrets: inherit` in order for the appropriate access tokens to be passed to this workflow.

#### <a name="kem-bench.yml-sig-bench.yml"></a> KEMs and signatures continuous benchmarking (`kem-bench.yml` and `sig-bench-yml`)

These workflows execute a benchmarkig framework to retrieve the performance of KEM and signature algorithms in CPU cycles.
When new algorithms are added to the codebase, they must be included inside the algorithms matrices found within these files.

## Travis CI

In the past, we used Travis CI to test on [some IBM platforms](PLATFORMS.md#tier-3-1) that are not supported by GitHub Actions.
Our Travis builds are currently disabled pending resolution of [issue #2068](https://github.com/open-quantum-safe/liboqs/issues/2068).
