# AppConfig PoC design

Builds on `POC_Scope.md`, which stays the source for scope and tests. This
document records how it gets built. Items marked **(call)** were chosen by
Claude and need your check.

## Intent
Show how Amazon Linux 2023 and Windows Server 2022 instances get configuration
at boot and by live push, and gather evidence for a `pinned` vs `latest`
recommendation. Not production.

## Keeping old versions
`aws_appconfig_hosted_configuration_version` replaces itself on any content
change, which would delete the version blue and pinned instances still need.

**(call)** Keep one file per version in `config/releases/` (`001.json`,
`002.json`), with one resource each through `for_each`. These files hold the
`env-poc` overrides and replace the single `env-poc.json`. A config change means
adding a file. Editing or removing an old file deletes its version.

Tested on 2026-12-22 with AWS provider 6.75.0 (`spike/`): after adding
`002.json`, versions 1 and 2 both existed with their own content, and
`terraform destroy` removed everything. Version numbers follow creation order,
so add one file per apply. On the first apply, start with `001.json` only.

The deployment uses the version from the highest file name.

## Version labels
`latest` mode returns a version label and no number. **(call)** Each version's
label comes from its file name (`r-001`). `config.meta` records mode, label,
fetch time and, in pinned mode, the number. Terraform outputs the number and
label together.

## AWS resources
- Application, `poc` environment, hosted freeform profile, a zero-duration
  zero-bake AllAtOnce strategy, and a deployment of the newest version
- Private S3 bucket holding the app
- IAM instance profile: the three `appconfig` actions, scoped to this
  application, `AmazonSSMManagedInstanceCore`, and **(call)** `s3:GetObject`
  on the app files
- Default VPC, public IPs, one security group allowing port **(call)** 8080
  from `allowed_cidr` only. No SSH or RDP
- Two launch templates per OS (blue, green), each with an ASG of 1 and
  `instance_refresh`. ASGs wait for the deployment
- AMIs from the public SSM parameters; **(call)** `t3.micro` Linux, `t3.medium`
  Windows

Variables: `region`, `allowed_cidr`, `blue_version`, `green_version`,
`config_mode` (default `pinned`), `appconfig_enabled` (default `true`).

On the first apply only version 1 exists, so blue and green both use 1. After
the first config change, set `green_version = 2`.

Where the scope's tests say "edit the JSON", add the next release file.

In `latest` mode a config change does not alter the launch template, so test 3
needs a manual instance refresh.

Launch templates set `http_tokens = "required"` and
`instance_metadata_tags = "enabled"`, and put the appconfig tags, including the
version, in `tag_specifications`.

## Config files
| File | Linux (`/etc/poc-app/`) | Windows (`C:\ProgramData\PocApp\`) |
|---|---|---|
| `base.json` | defaults, written by user data, never modified | same |
| `config.json` | what the app reads | same |
| `config.meta` | version details | same |

User data writes `base.json` and copies it to `config.json` before the fetch, so
an opted-out instance has config. The fetch script deep-merges the fetched JSON
over `base.json`: objects merge key by key; arrays and single values are
replaced. It writes a temp file in the same folder and renames it.

A change to `base.json` reaches instances only through a new launch template
version and instance refresh, not through the SSM push.

## App
Python standard library only. `GET /` returns the config and `config.meta` as
JSON. Linux: systemd unit, reload on SIGHUP, installed disabled. Windows:
**(call)** run as a service through a pinned, checksum-verified WinSW release,
installed with manual start. Python is preinstalled on AL2023; on Windows user
data installs a pinned python.org release.

## Fetch scripts
As in step 3. Additions:
- Exit non-zero on an empty response, invalid JSON, a non-object root, or pinned
  mode without a version.
- **(call)** The version argument applies to pinned mode. In latest mode it is
  logged and ignored.
- Bash uses the preinstalled `python3` to validate and merge.

## Boot and live push
Terraform's `templatefile()` puts the script contents into user data.

- Linux: cloud-init `write_files` writes `/usr/local/bin/fetch-config.sh`; it
  runs under `set -e`; on success, `systemctl enable --now app`.
- Windows: a `<powershell>` block writes
  `C:\ProgramData\AppConfig\Fetch-Config.ps1` and runs it, checking
  `$LASTEXITCODE`; on success, the service is set to Automatic and started.

Both install the app and write `base.json` before fetching.

SSM document: one step per OS, selected by platform, with a `version` parameter
limited to digits. It fetches, then reloads (Linux) or restarts (Windows) only
if the fetch succeeded. Target by tag with `--max-concurrency 25%
--max-errors 1`.

## Testing
The seven tests in step 7, on both OSes, with results in `docs/results.md`.
Expected for test 7: a new pinned instance gets its tagged version, not the
pushed one; a new latest instance gets the deployed one. Run it once per mode.

- Test 2 reads the cloud-init log (Linux) and the EC2Launch log (Windows).
- Test 3 in pinned mode: raise `blue_version` or `green_version`, apply and
  refresh. Set them back as needed before test 6.
- Test 4 in pinned mode: pass the new version to the SSM document; without it,
  servers refetch their tagged version and nothing changes.
- Timing: the fetch scripts log start and end times; live push time runs from
  `send-command` to the endpoint showing the new value.

## ADR write-up
`docs/results.md` records boot fetch time, live push time, failure behaviour,
the IAM policy, Windows/Linux differences and the pinned vs latest
recommendation. You send it to the reviewer and Brian.

## Cost and teardown
Four instances run at baseline, two of them Windows. Tear down when testing
ends.

## Out of scope
Feature flags, validators, alarm rollback, the AppConfig agent, secrets, and the
"After the POC" list.
