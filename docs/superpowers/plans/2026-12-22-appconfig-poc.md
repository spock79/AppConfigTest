# AppConfig PoC Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver AppConfig configuration to AL2023 and Windows Server 2022 instances at boot and by live push, and record evidence for `pinned` vs `latest`.

**Architecture:** A flat Terraform root creates the AppConfig resources, one hosted version per release file, and blue/green ASGs per OS. User data installs a small Python HTTP service, runs a fetch script and starts the service only on success. An SSM document re-runs the script for live changes.

**Tech Stack:** Terraform 1.17, AWS provider 6.x, Python 3 (stdlib), bash + AWS CLI v2, PowerShell 5.1 + AWS Tools, systemd, WinSW 2.12.0.

**Spec:** `docs/superpowers/specs/2026-12-22-appconfig-poc-design.md` (read it and `POC_Scope.md`).

## Global Constraints

- Region `us-east-1`, default VPC, AWS profile `appconfig-poc`.
- Before any Terraform command: `$env:TF_DATA_DIR = "$env:LOCALAPPDATA\terraform-data\appconfig"` (`Z:` is a network share).
- Terraform binary: `C:\Users\kaush\terraform_1.17.3_windows_amd64\terraform.exe`.
- Local Python is `python` (there is no `python3` or `jq` on this machine). Server code must run on Python 3.9.
- Ask the user before `terraform apply`, `terraform destroy` or `aws ssm send-command`.
- Never edit or remove an applied file in `config/releases/`.
- No secrets in config or user data. No state, plan files or `.tfvars` in git.
- Port 8080, open to `allowed_cidr` only. No SSH or RDP.
- Tags: `appconfig-enabled`, `appconfig-app`, `appconfig-env`, `appconfig-profile`, `appconfig-version`, `appconfig-mode`. The `-app`, `-env` and `-profile` values are AppConfig **IDs**.
- Directories: Linux `/etc/poc-app/`, Windows `C:\ProgramData\PocApp\`; each holds `base.json`, `config.json`, `config.meta`.
- `config.meta` is JSON: `{"mode":"pinned","label":"r-001","version":1,"fetchedAt":"<ISO 8601>"}`; `version` is `null` in latest mode.
- Service name on both OSes: `app`.
- Terraform tests use `mock_provider "aws"` and create nothing.

## Review Focus

1. Instance tags missing (IMDS 404): no `appconfig-enabled` exits 0; pinned with no version exits non-zero (Tasks 2, 3).
2. A release file that is not a JSON object fails `terraform plan`; a bad fetched body leaves `config.json` unchanged (Tasks 2, 3, 4).
3. Release names that sort wrongly (`10.json` before `2.json`) are rejected (Task 4).
4. A failed live push leaves the running app and its config as they were (Tasks 2, 3, 7).
5. Reload with a corrupt `config.json` keeps the last good values (Task 1).

---

### Task 1: Repository and test app

**Files:**
- Create: `.gitignore`, `config/base.json`, `config/releases/001.json`, `app/server.py`
- Test: `tests/test_server.py`

**Interfaces:**
- Produces: `class Store(app_dir: str)` with `reload() -> bool` and `snapshot() -> dict` returning `{"config": dict, "meta": dict | None}`; `make_server(store: Store, port: int) -> ThreadingHTTPServer`. Env vars `POC_APP_DIR` (required), `POC_APP_PORT` (default 8080). `SIGHUP` calls `reload()` where the signal exists.
- Produces: `base.json` = `{"greeting":"hello","logLevel":"info","timeout":30}`; `001.json` = `{"logLevel":"debug"}`.

- [ ] **Step 1:** `git init` on a branch `poc`; `.gitignore` covers `*.tfstate*`, `*.tfplan`, `tfplan`, `*.tfvars`, `.terraform/`, `__pycache__/`. Keep `.terraform.lock.hcl`.
- [ ] **Step 2: Write failing tests**

```python
def test_get_returns_config_and_meta():   # write both files in a temp dir, serve on port 0
    assert body == {"config": {"greeting": "hello"}, "meta": {"label": "r-001"}}
def test_missing_meta_is_null():
    assert store.snapshot()["meta"] is None
def test_reload_picks_up_change():
    assert store.reload() is True
    assert store.snapshot()["config"]["greeting"] == "new"
def test_reload_keeps_last_good_on_corrupt_file():
    assert store.reload() is False
    assert store.snapshot()["config"]["greeting"] == "hello"
```

- [ ] **Step 3:** Run `python -m unittest discover tests -v`. Expected: FAIL (no module).
- [ ] **Step 4:** Implement `app/server.py` with `http.server`; read files with `utf-8-sig`; `GET /` returns JSON, other paths 404.
- [ ] **Step 5:** Run the tests. Expected: 4 pass.
- [ ] **Step 6:** Commit `feat: add config test app`.

### Task 2: Linux fetch script

**Files:**
- Create: `scripts/fetch-config.sh` (LF line endings; add `*.sh text eol=lf` to `.gitattributes`)
- Test: `tests/test_fetch.sh`

**Interfaces:**
- Consumes: `base.json`, tag names, `config.meta` format.
- Produces: `fetch-config.sh [VERSION]`; empty string means no override. Env overrides for tests: `APP_DIR` (default `/etc/poc-app`), `IMDS_URL` (default `http://169.254.169.254`), `PYTHON` (default `python3`). Exit 0 on success or opt-out, non-zero otherwise.

Behaviour:
- IMDSv2: PUT `/latest/api/token`, then `/latest/meta-data/tags/instance/<tag>` and `/latest/meta-data/placement/region`, using `curl -f`.
- Pinned: `aws appconfig get-hosted-configuration-version --application-id --configuration-profile-id --version-number <file>`; label from `VersionLabel` in the printed JSON.
- Latest: `aws appconfigdata start-configuration-session` (`--application-identifier --environment-identifier --configuration-profile-identifier`), then `get-latest-configuration --configuration-token <t> <file>`. A version argument is logged as ignored.
- Deep merge over `base.json`: objects merge by key; arrays and scalars replace.
- Temp files in `APP_DIR`, `chmod 0644` (the app runs unprivileged), then `mv`: `config.json`, then `config.meta`.
- Log `start <ISO>` and `done <ISO>` for timing.

- [ ] **Step 1: Write failing tests.** `test_fetch.sh` puts stub `curl` and `aws` executables first on `PATH`, driven by variables, and runs each case in a fresh `APP_DIR`:

| Case | Assert |
|---|---|
| `enabled_missing`, `enabled_false` | exit 0, `config.json` unchanged, `aws` not called |
| `pinned_ok` | merged `logLevel=debug`, `greeting=hello`; meta `version=1`, `label=r-001` |
| `latest_ok` | meta `mode=latest`, `version=null` |
| `arg_overrides_tag` | arg `2` calls `--version-number 2` |
| `latest_ignores_arg` | no `--version-number` in calls |
| `deep_merge` | base `{"a":{"x":1,"y":2},"l":[1,2]}` + `{"a":{"y":3},"l":[9]}` gives `{"a":{"x":1,"y":3},"l":[9]}` |
| `no_version_pinned`, `aws_fails`, `empty_body`, `invalid_json`, `array_root` | exit non-zero, `config.json` unchanged, no temp files left |

- [ ] **Step 2:** Run `PYTHON=python bash tests/test_fetch.sh`. Expected: FAIL (script missing).
- [ ] **Step 3:** Implement the script with `set -euo pipefail` and a cleanup `trap`; validate and merge with `$PYTHON`.
- [ ] **Step 4:** Run the tests. Expected: all cases pass.
- [ ] **Step 5:** Commit `feat: add Linux fetch script`.

### Task 3: Windows fetch script

**Files:**
- Create: `scripts/Fetch-Config.ps1`
- Test: `tests/Test-FetchConfig.ps1`

**Interfaces:**
- Consumes: same behaviour and cases as Task 2.
- Produces: `Fetch-Config.ps1 [-Version <string>] [-AppDir <path>] [-ImdsUrl <url>]` with the same defaults and exit codes.

Uses `Invoke-RestMethod` for IMDS; `Get-APPCHostedConfigurationVersion`, `Start-APPCDConfigurationSession`, `Get-APPCDLatestConfiguration` with `-Region` and `-Select '*'` (content arrives as a stream). PowerShell 5.1 has no deep merge, so write a recursive one; `ConvertTo-Json -Depth 20`; write UTF-8 without BOM.

- [ ] **Step 1:** Check the three cmdlet names, parameters and response properties against the AWS Tools for PowerShell reference.
- [ ] **Step 2: Write failing tests** for every case in Task 2's table, using global mock functions for `Invoke-RestMethod` and the cmdlets, plus `single_item_array_stays_array` (`{"l":[9]}` is still an array in the output).
- [ ] **Step 3:** Run `powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-FetchConfig.ps1`. Expected: FAIL.
- [ ] **Step 4:** Implement with `$ErrorActionPreference = 'Stop'` and `try/catch/finally`.
- [ ] **Step 5:** Run the tests. Expected: all cases pass.
- [ ] **Step 6:** Commit `feat: add Windows fetch script`.

### Task 4: AppConfig resources

**Files:**
- Create: `versions.tf`, `providers.tf`, `variables.tf`, `appconfig.tf`
- Test: `tests/appconfig.tftest.hcl`

**Interfaces:**
- Produces variables: `region` ("us-east-1"), `allowed_cidr` (no default), `blue_version` (1), `green_version` (1), `config_mode` ("pinned"; pinned or latest), `appconfig_enabled` (true).
- Produces: `aws_appconfig_application.poc` ("appconfig-poc"), `aws_appconfig_environment.poc` ("poc"), `aws_appconfig_configuration_profile.app` ("poc-app", `location_uri = "hosted"`), `aws_appconfig_hosted_configuration_version.release[<file>]`, `local.release_files`, `local.latest_release`, `aws_appconfig_deployment.latest`.

Details: `release_files = sort(fileset("${path.module}/config/releases", "*.json"))`; `version_label = "r-${trimsuffix(each.key, ".json")}"`; custom strategy with duration 0, bake 0, growth 100, `replicate_to = "NONE"`. Preconditions on the version resource: name matches `^\d{3}\.json$` and `can(keys(jsondecode(...)))`. The provider takes profile from `AWS_PROFILE`.

- [ ] **Step 1: Write failing test**

```hcl
run "releases" {
  command = plan
  variables { allowed_cidr = "203.0.113.10/32" }
  assert {
    condition     = aws_appconfig_hosted_configuration_version.release["001.json"].version_label == "r-001"
    error_message = "label must come from the file name"
  }
  assert {
    condition     = local.latest_release == "001.json"
    error_message = "latest release must be the highest file name"
  }
}
run "bad_mode" {
  command = plan
  variables {
    allowed_cidr = "203.0.113.10/32"
    config_mode  = "newest"
  }
  expect_failures = [var.config_mode]
}
```

- [ ] **Step 2:** Run `terraform init`, then `terraform test`. Expected: FAIL.
- [ ] **Step 3:** Implement the four files. Unlike `spike/`, set no `profile` in the provider; set `default_tags` `project = "appconfig-poc"`.
- [ ] **Step 4:** Run `terraform fmt -check; terraform validate; terraform test`. Expected: pass.
- [ ] **Step 5:** Commit `feat: add AppConfig resources`.

### Task 5: IAM, S3 and network

**Files:**
- Create: `iam.tf`, `s3.tf`, `network.tf`
- Test: `tests/iam.tftest.hcl`

**Interfaces:**
- Produces: `aws_iam_instance_profile.app`, `aws_s3_bucket.artifacts` (`bucket_prefix = "appconfig-poc-"`, `force_destroy = true`, public access blocked), `aws_s3_object.server` (key `app/server.py`, `source_hash`), `aws_security_group.app`, `data.aws_subnets.default`.

IAM policy (`jsonencode`, not the policy data source, so mocks work):
- `appconfig:GetHostedConfigurationVersion` on the application, configuration profile and `.../configurationprofile/<profile>/hostedconfigurationversion/*` ARNs
- `appconfig:StartConfigurationSession`, `appconfig:GetLatestConfiguration` on `application/<app>/environment/<env>/configuration/<profile>`
- `s3:GetObject` on `<bucket>/app/*`
- Attach `AmazonSSMManagedInstanceCore`.

Security group: ingress TCP 8080 from `var.allowed_cidr`; egress all.

- [ ] **Step 1:** Write failing test asserting the ingress `from_port == 8080`, its CIDR equals `allowed_cidr`, and no rule opens 22 or 3389.
- [ ] **Step 2:** Run `terraform test`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `terraform validate; terraform test`. Expected: pass.
- [ ] **Step 5:** Commit `feat: add instance role, artifact bucket and security group`.

### Task 6: User data, launch templates and ASGs

**Files:**
- Create: `app/app.service`, `app/app.xml`, `templates/userdata-linux.yaml.tftpl`, `templates/userdata-windows.ps1.tftpl`, `compute.tf`
- Test: `tests/compute.tftest.hcl`, `tests/test_userdata_size.py`

**Interfaces:**
- Consumes: scripts, server, role, bucket, AppConfig IDs.
- Produces: `aws_launch_template.app[k]`, `aws_autoscaling_group.app[k]` for `k` in `linux-blue`, `linux-green`, `windows-blue`, `windows-green`; names `appconfig-poc-<k>`. Variable `winsw_sha256` (string).

User data:
- Linux (`#cloud-config`): `write_files` with `encoding: b64` for the fetch script (0755), `base.json` and `app.service`. One `runcmd` block under `set -eu`: copy `base.json` to `config.json`, `aws s3 cp` the server, create user `pocapp`, run the fetch, `systemctl enable --now app`. Unit: `User=pocapp`, `Environment=POC_APP_DIR=/etc/poc-app`, `ExecReload=/bin/kill -HUP $MAINPID`.
- Windows (`<powershell>`): `$ErrorActionPreference='Stop'`; write script, `base.json` and `app.xml` from base64; copy `base.json` to `config.json`; install Python `https://www.python.org/ftp/python/3.12.10/python-3.12.10-amd64.exe` silently to `C:\Python312`; `Read-S3Object` the server; download WinSW `v2.12.0/WinSW-x64.exe` from its GitHub release and compare SHA-256; install service `app` with manual start; open the Windows firewall for 8080; run the fetch with `powershell -File`; exit on non-zero `$LASTEXITCODE`; `Set-Service app -StartupType Automatic; Start-Service app`.

Launch templates: AMIs from `data.aws_ssm_parameter` (`/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64`, `/aws/service/ami-windows-latest/Windows_Server-2022-English-Full-Base`); `t3.micro` / `t3.medium`; `metadata_options { http_tokens = "required", instance_metadata_tags = "enabled" }`; instance `tag_specifications` with the six tags, version from blue or green variable; precondition `version <= length(local.release_files)`.

ASGs: min 1, desired 1, max 2; `launch_template.version = latest_version`; `instance_refresh` Rolling with `min_healthy_percentage = 0`; `depends_on` the deployment, `aws_s3_object.server` and the role policy.

- [ ] **Step 1:** Download WinSW once into the scratchpad, `Get-FileHash`, and set the value as `winsw_sha256`'s default.
- [ ] **Step 2: Write failing tests.** tftest: four templates; `http_tokens == "required"`; tags enabled; `appconfig-version` follows `green_version` for `*-green`; `green_version = 2` with one release expects failure on the launch template. Python: base64 size of `Fetch-Config.ps1` + `base.json` + `app.xml` plus the Windows template is under 15000 bytes (EC2 limit 16 KB raw).
- [ ] **Step 3:** Run `terraform test; python -m unittest tests.test_userdata_size -v`. Expected: FAIL.
- [ ] **Step 4:** Implement. In templates write shell and PowerShell `${...}` as `$${...}`.
- [ ] **Step 5:** Run `terraform fmt -check; terraform validate; terraform test` and the Python tests. Expected: pass.
- [ ] **Step 6:** Commit `feat: add user data, launch templates and ASGs`.

### Task 7: SSM document, outputs and README

**Files:**
- Create: `ssm.tf`, `outputs.tf`, `README.md`
- Test: `tests/ssm.tftest.hcl`

**Interfaces:**
- Produces: `aws_ssm_document.apply` named `appconfig-poc-apply` (Command, schema 2.2, parameter `version`, default `""`, `allowedPattern = "^[0-9]*$"`). Outputs `releases` (file → `{version, label}`), `document_name`, `asg_names`.

Steps, each with a `platformType` precondition:
- Linux: `set -e`; `/usr/local/bin/fetch-config.sh '{{ version }}'`; `systemctl reload app`.
- Windows: `& 'C:\ProgramData\AppConfig\Fetch-Config.ps1' -Version '{{ version }}'`; `if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }`; `Restart-Service app`.

- [ ] **Step 1:** Write failing test: decoded content has `schemaVersion == "2.2"`, two steps, and the version pattern above.
- [ ] **Step 2:** Run `terraform test`. Expected: FAIL.
- [ ] **Step 3:** Implement. README covers setup (`TF_DATA_DIR`, `AWS_PROFILE`, `allowed_cidr`), adding a release, this command, and teardown:

```powershell
aws ssm send-command --document-name appconfig-poc-apply --targets "Key=tag:appconfig-enabled,Values=true" --parameters "version=2" --max-concurrency 25% --max-errors 1
```

- [ ] **Step 4:** Run `terraform test`. Expected: pass.
- [ ] **Step 5:** Commit `feat: add SSM live push and docs`.

### Task 8: Deploy, test and record

**Files:**
- Create: `docs/results.md`, `config/releases/002.json` (`{"logLevel":"warn"}`)

Needs the user: `kaushik-user` currently has AppConfig access only. EC2, Auto Scaling, IAM, S3 and SSM are also required. Ask before every apply, destroy and send-command.

- [ ] **Step 1:** Confirm permissions, then `terraform plan -out=tfplan` with `002.json` not yet present (move it in at test 4). Review with the user, then apply.
- [ ] **Step 2:** Test 1 (clean boot) on all four instances; record boot fetch time from instance launch and the script's log lines.
- [ ] **Step 3:** Test 2 (fetch failure): deny the appconfig actions, refresh, confirm the app is stopped and find the error in `/var/log/cloud-init-output.log` and `C:\ProgramData\Amazon\EC2Launch\log\`. Restore.
- [ ] **Step 4:** Test 5 (opt-out): `appconfig_enabled=false`; endpoint shows base values only. Restore.
- [ ] **Step 5:** Test 4 (live push): add `002.json`, apply, confirm versions 1 and 2 both exist, send the command with `version=2`; time it until the endpoint changes. Then confirm a push with `version=99` fails and leaves the app serving.
- [ ] **Step 6:** Test 7 (drift) in pinned mode: scale one ASG to 2, record the new instance's version. Repeat in `latest` mode (apply `config_mode=latest`, push, scale out).
- [ ] **Step 7:** Test 3 (environment change): raise the version variable (pinned) or run `start-instance-refresh` (latest).
- [ ] **Step 8:** Test 6 (blue/green): pinned, `blue_version=1`, `green_version=2`.
- [ ] **Step 9:** Write `docs/results.md`: boot fetch and live push times, failure behaviour, IAM policy, Linux/Windows differences, pinned vs latest recommendation. The user sends it to the reviewer and Brian.
- [ ] **Step 10:** With approval, `terraform destroy`; confirm no instances or AppConfig applications remain. Commit `docs: record PoC results`.
