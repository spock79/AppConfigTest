# AppConfig PoC

Scope: `POC_Scope.md`. Design: `docs/superpowers/specs/`.

## Setup (PowerShell)
```powershell
$env:AWS_PROFILE = "appconfig-poc"
$env:TF_DATA_DIR = "$env:LOCALAPPDATA\terraform-data\appconfig"   # Z: is too slow for the provider
$env:TF_VAR_allowed_cidr = "$((Invoke-RestMethod https://checkip.amazonaws.com).Trim())/32"
terraform init
terraform plan -out=tfplan
terraform apply tfplan
```

The AWS user needs AppConfig, EC2, Auto Scaling, IAM, S3 and SSM permissions.
Four instances run while deployed, two of them Windows.

## Change config
Add the next file in `config/releases/` (`002.json`) and apply. Add one file per
apply. **Never edit or remove an applied file**: that deletes its version.

## Redeploying
After `terraform destroy`, version numbers start again at 1 in the order the
versions are created. If there is more than one release file, move all but
`001.json` out of `config/releases/`, apply, then put them back one per apply.

The AMI is fixed when the launch templates are first created. Redeploy to move
to a newer one.

## Live push
```powershell
aws ssm send-command --document-name appconfig-poc-apply --targets "Key=tag:appconfig-enabled,Values=true" --parameters "version=2" --max-concurrency 25% --max-errors 1
```
In pinned mode, pass the new version; without it each instance refetches the
version in its tag. In latest mode, omit `--parameters`.

## See the result
```powershell
aws ec2 describe-instances --filters "Name=tag:Name,Values=appconfig-poc-*" "Name=instance-state-name,Values=running" --query "Reservations[].Instances[].[Tags[?Key=='Name']|[0].Value,InstanceId,PublicIpAddress]" --output table
curl.exe http://<public-ip>:8080/
```

Logs: `/var/log/cloud-init-output.log` (Linux),
`C:\ProgramData\Amazon\EC2Launch\log\` (Windows). Shell access: SSM Session
Manager.

## Test locally (no AWS resources)
```powershell
python -m unittest discover tests
& "C:\Program Files\Git\bin\bash.exe" -c "PYTHON=python bash tests/test_fetch.sh"
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-FetchConfig.ps1
terraform test
```

## Teardown
```powershell
terraform destroy
```
