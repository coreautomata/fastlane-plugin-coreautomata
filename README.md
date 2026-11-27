# fastlane-plugin-coreautomata

<!-- coreautomata-mirror-header -->
> This repository is the published copy of the CoreAutomata fastlane plugin. The files in this
> repository are under the MIT licence (see `LICENSE`). The CoreAutomata service they call
> and the CoreAutomata CLI (`@coreautomata/cli`) they run are proprietary, commercial
> software: they need a CoreAutomata account and follow the CoreAutomata terms of service
> (https://www.coreautomata.com/terms). The MIT licence covers only the files in this
> repository, not the service or the CLI.
>
> Releases are published here from CoreAutomata's own source; this repository is not where the
> code is developed, so pull requests are not merged here. Report problems through CoreAutomata
> support or as an issue in `coreautomata/fastlane-plugin-coreautomata`.
<!-- /coreautomata-mirror-header -->

A [fastlane](https://fastlane.tools) plugin that runs test cases from your
[CoreAutomata](https://www.coreautomata.com) project library on your own paired Android
and iOS devices, waits for the result, writes a JUnit report and fails the lane on test
failures.

> CoreAutomata is a proprietary, commercial service: you need a CoreAutomata account and
> an API key. This plugin is a thin wrapper, MIT-licensed (see [LICENSE](LICENSE)), around
> the CoreAutomata CLI (`@coreautomata/cli`), which it downloads from npm and runs with
> `npx`. The MIT licence covers this plugin only, not the CoreAutomata service or CLI.

Development happens in the CoreAutomata CLI repository; this repository is a published
copy. Issues are welcome here.

## Getting started

```bash
fastlane add_plugin coreautomata
```

The machine needs Node.js 20.3 or newer with `npx` on `PATH`.

Create a key just for CI on the CoreAutomata **Integrations** page (scopes `read` and
`run` only, never `author`; limited to the projects CI runs; a monthly action budget, a
daily device-minute limit and an expiry date) and store it as a secret CI variable named
`COREAUTOMATA_API_KEY`. Never write the key in the Fastfile: the plugin reads it from the
environment and hands it to the CLI only through the CLI's environment, never on its
command line, and never prints it.

```ruby
lane :device_tests do
  gradle(task: "assembleRelease")
  coreautomata_run(
    project: ENV["COREAUTOMATA_PROJECT"],
    smoke: true,
    upload_app: true # the APK gradle just built (or the IPA from gym)
  )
end
```

```ruby
lane :regression do
  result = coreautomata_run(project: "<project_id>", tag: ["login", "checkout"], fail_on: "never")
  UI.message("#{result[:passed]} passed, #{result[:failed]} failed: #{result[:board_url]}")
end
```

## Options

| Option | Env variable | Default | Notes |
|---|---|---|---|
| `api_key` | `COREAUTOMATA_API_KEY` | | Required, sensitive. Set the env variable from a CI secret. |
| `project` | `COREAUTOMATA_PROJECT` | | Required. |
| `tag` / `cases` / `folder` / `smoke` | `COREAUTOMATA_TAG`, `_CASES`, `_FOLDER`, `_SMOKE` | | Exactly one. `tag` and `cases` take an array or a comma-separated string. |
| `build` | `COREAUTOMATA_BUILD` | | `latest` or a build id; empty for the newest build with cases. |
| `app` | `COREAUTOMATA_APP` | | An `.apk`, `.xapk` or `.ipa` to upload (carrying cases from the latest build) and install before the run. |
| `upload_app` | `COREAUTOMATA_UPLOAD_APP` | `false` | Use the APK (`gradle`) or IPA (`gym`) built earlier in the lane as `app`. |
| `devices` | `COREAUTOMATA_DEVICES` | `auto` | `auto` or up to 5 device ids. |
| `wait` | `COREAUTOMATA_WAIT` | `true` | Wait for the result. |
| `junit_path` | | `fastlane/test_output/coreautomata-junit.xml` | |
| `summary_path` | | `fastlane/test_output/coreautomata-summary.md` | A Markdown summary: counts, a link, up to 20 failures. |
| `fail_on` | `COREAUTOMATA_FAIL_ON` | `failed` | `never` fails the lane only on errors. |
| `timeout` | `COREAUTOMATA_TIMEOUT` | 3600 | Seconds to wait once the run started. |
| `queue_timeout` | `COREAUTOMATA_QUEUE_TIMEOUT` | 900 | Seconds to keep retrying while the key's run limit or the device is busy. |
| `idempotency_key` | `COREAUTOMATA_IDEMPOTENCY_KEY` | | Empty: derived from the CI build (see below). |
| `base_url` | `COREAUTOMATA_API_BASE` | | Empty for `https://api.coreautomata.com`. |
| `cli_package` | `COREAUTOMATA_CLI_PACKAGE` | `@coreautomata/cli@0.4.0` | The exact CLI version this release was tested with. |

The options mirror the CoreAutomata GitHub Action's inputs (`api-key` is `api_key`, and so
on), plus `upload_app`, `summary_path`, `timeout` and `queue_timeout`.

## Results

The action returns a hash (`:run_id`, `:status`, `:board_url`, `:passed`, `:failed`,
`:flaky`, `:junit_path`, `:summary_path`, `:exit_code`) and sets
`lane_context[SharedValues::COREAUTOMATA_RUN_ID]`, `COREAUTOMATA_RUN_STATUS`,
`COREAUTOMATA_BOARD_URL`, `COREAUTOMATA_JUNIT_PATH` and `COREAUTOMATA_SUMMARY_PATH`,
also when it fails the lane (read them in an `error` block).

| CLI exit | Meaning | Lane |
|---|---|---|
| 0 | passed (or started, with `wait: false`) | continues |
| 1 | test failures | `UI.test_failure!` (continues with `fail_on: "never"`) |
| 2 | option or key problem (including a rejected key) | `UI.user_error!` |
| 3 | API, device or infrastructure error, or `queue_timeout` reached | `UI.build_failure!` |
| 4 | `timeout` reached; the run keeps going on the server | `UI.build_failure!` |

`COREAUTOMATA_RUN_STATUS` is `not_started` when the API refused to start the run.

`timeout` + `queue_timeout` (900 s by default) + the upload time must stay below your
CI's job time limit, together with the rest of the lane, so the CLI, not the CI, ends the
wait and still writes the report.

## Retries

On Bitrise, Codemagic, GitLab CI, Jenkins and GitHub Actions the CLI sends a default
idempotency key built from the CI's build id. It makes the CLI's own request retries,
and a repeat call with the same options inside one build, return the run already started
instead of starting and charging a second one. A CI retry or rebuild gets a new build id
and starts a new, charged run. Elsewhere (for example on a laptop) set `idempotency_key`
if you retry. Two identical `coreautomata_run` calls in one build need their own
`idempotency_key`.

## What the plugin sends

The plugin runs `npx --yes --package=<cli_package> -- coreautomata run ...` (no shell),
which downloads the pinned CLI from npm. The CLI calls the CoreAutomata API
(`https://api.coreautomata.com`) with your key and the options above, and uploads the
`app` file when you set one.

## Tested with

| | Version |
|---|---|
| `@coreautomata/cli` | 0.4.0 |
| Node.js | 20.3 or newer |
| Node.js tested | 26.0.0 |
| Ruby | 2.6.10 (the action's logic, run against a local fake CoreAutomata API); rspec and rubocop on 3.1 to 3.4 run in this repository's CI (pending the first run) |
| fastlane | 2.220 or newer (a real lane run is pending) |

## Development

```bash
bundle install
bundle exec rake   # rspec and rubocop
```

`fastlane/Fastfile` has a sample lane that talks to a local fake CoreAutomata API
(`node test/fake-api.mjs`) instead of the real service.
