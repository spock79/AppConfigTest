# AWS AppConfig PoC (Terraform)

## Source of truth
`POC_Scope.md` defines the scope (steps 0-8 and the post-PoC list). Read it
before planning or writing code. If this file disagrees with it, the scope file
wins.

## Purpose
Show how Amazon Linux 2023 and Windows Server 2022 instances get configuration
from AWS AppConfig, both at boot and as a live push, and recommend `pinned` or
`latest` mode in an ADR. It is not production infrastructure.

## Status
Code for plan tasks 1-7 is written and tested locally; nothing is deployed. See README.md.

## How it fits together
- `terraform apply` stands in for the Git pipeline. `config/base.json` and
  `config/env-poc.json` are the inputs.
- AppConfig: one application, a `poc` environment, a hosted freeform profile
  holding `env-poc.json`, an AllAtOnce strategy and a deployment.
- Instances read the `appconfig-enabled`, `-app`, `-env`, `-profile`,
  `-version` and `-mode` tags through IMDSv2.
- A fetch script validates the JSON, merges it over `base.json`, writes a temp
  file, renames it to the fixed path and writes `config.meta` (version and
  timestamp).
- `pinned` mode calls `get-hosted-configuration-version`. `latest` mode calls
  `start-configuration-session` then `get-latest-configuration`, which returns
  what is deployed.
- User data fetches first and starts the app only if the fetch succeeds.
- Blue (version N) and green (version N+1) ASGs exist for each OS.
- Live changes go through an SSM Command document (`send-command` by tag,
  `--max-concurrency 25% --max-errors 1`).

## Fixed requirements
- App: minimal service with an HTTP endpoint. Re-reads config on SIGHUP (Linux)
  or restart (Windows). Installed but not enabled on boot; user data enables it
  after a successful fetch.
- Scripts: `fetch-config.sh` (bash, AWS CLI v2) and `Fetch-Config.ps1`
  (PowerShell, AWS Tools) behave the same. Exit 0 without fetching when
  `appconfig-enabled` is not `true`. Exit non-zero and log on any failure.
  Accept an optional version argument that overrides the tag.
- Scripts reach instances through `templatefile()` user data:
  `/usr/local/bin/fetch-config.sh` and
  `C:\ProgramData\AppConfig\Fetch-Config.ps1`.
- Launch templates: `http_tokens = "required"`,
  `instance_metadata_tags = "enabled"`, appconfig tags in `tag_specifications`,
  and `instance_refresh` on each ASG.
- IAM: `appconfig:GetHostedConfigurationVersion`,
  `appconfig:StartConfigurationSession`,
  `appconfig:GetLatestConfiguration`, plus `AmazonSSMManagedInstanceCore`.

## Out of scope
Feature flag profiles, Lambda validators, CloudWatch alarm rollback, the
AppConfig agent or Lambda extension, secrets handling, and everything under
"After the POC" (boot-time units, AMI baking, re-fetch on every boot, a real
pipeline).

## Keeping old versions
Changing a `aws_appconfig_hosted_configuration_version` replaces it and deletes
the previous version. Use one file per version in `config/releases/` with
`for_each`, and never edit an applied file. Tested in `spike/` (2026-12-22).
These files replace the single `config/env-poc.json` named in the scope and
elsewhere in this file.

## Decisions
Agreed with the user:
- App language: Python on both OSes (service wrapper on Windows)
- The whole PoC runs in AWS, in `us-east-1` and the default VPC
- Access through SSM only; HTTP port open to the user's IP; no load balancer

## What `base.json` is
The default configuration an instance has before AppConfig overrides it. It is
not uploaded to AppConfig. `env-poc.json` is, and its values win in the merge.

- `base.json` is delivered by user data

## Design
`docs/superpowers/specs/2026-12-22-appconfig-poc-design.md` covers paths, merge
rules, version retention and labels. It is awaiting the user's approval; write
no code until then.

## Layout (proposed)
```
*.tf                # AppConfig, IAM, launch templates, ASGs, SSM document
config/             # base.json, env-poc.json
app/                # test service for both OSes
scripts/            # fetch-config.sh, Fetch-Config.ps1
templates/          # user data templates
README.md           # run, test and tear down
docs/results.md     # test timings and ADR notes
```

## Commands
`Z:` is a network share, and the AWS provider is too slow to start from it. Set
`TF_DATA_DIR` to a local folder before any Terraform command, for example
`$env:TF_DATA_DIR = "$env:LOCALAPPDATA\terraform-data\appconfig"` (use a
different folder per root module). Use AWS profile `appconfig-poc`.

```bash
terraform init
terraform fmt -recursive
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
terraform destroy
```

## Guardrails
- Ask before `terraform apply`, `terraform destroy` or `aws ssm send-command`
- Never commit state, plan files, real `.tfvars` or credentials
- No secrets in AppConfig documents or user data
- Check provider and AWS docs when unsure of an argument or API

## Done when
The seven tests in step 7 pass on both operating systems:
1. Clean boot shows merged values
2. Fetch failure leaves the app stopped, with the error in the cloud-init or
   EC2Launch log
3. Config change plus instance refresh shows new values
4. SSM live change shows new values without a refresh (timed)
5. `appconfig-enabled=false` runs on base config only
6. Blue shows N and green shows N+1
7. After a live push, a scaled-out instance's version is recorded for both modes

Then write up step 8 for the ADR: boot fetch and live push times, failure
behaviour, the IAM policy, Linux/Windows differences and the pinned vs latest
recommendation. The user sends it to the reviewer and Brian.
