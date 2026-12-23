AppConfig POC


Step 0: Scope
• Create Two test apps, one that will run on Amazon Linux 2023 and the other that will run on Windows Server 2022. Each should a minimal service that reads contents of a config file from a fixed path, shows its values on an HTTP endpoint, and re-reads it on SIGHUP (Linux) or restart (Windows).
• The app is installed but not set to start on boot. User data starts it, which avoids a race.
• A config folder in the repo with base.json and env-poc.json. Running terraform apply stands in for the Git pipeline.
• The script takes a mode=pinned|latest flag, so you can test both meanings of the version number.

Step 1: AppConfig resources (Terraform)
• aws_appconfig_application, an environment called poc, and a hosted freeform configuration profile
• aws_appconfig_hosted_configuration_version with content from env-poc.json
• An AllAtOnce deployment strategy and an aws_appconfig_deployment, needed for latest mode
On your first config change, check that Terraform doesn't delete the previous version. Blue/green needs it to stay.

Step 2: IAM instance profile
• appconfig:GetHostedConfigurationVersion, StartConfigurationSession and GetLatestConfiguration
• AmazonSSMManagedInstanceCore, for Run Command

Step 3: Fetch scripts
Write fetch-config.sh in bash with AWS CLI v2, and Fetch-Config.ps1 in PowerShell with AWS Tools. Both follow the same logic:
1.  Read the instance tags through IMDSv2: appconfig-enabled, -app, -env, -profile, -version and -mode.
2.  If appconfig-enabled isn't true, exit 0.
3.  Fetch the config: in pinned mode, get-hosted-configuration-version; in latest mode, start-configuration-session and then get-latest-configuration.
4.  Validate the JSON, merge it over base.json, write it to a temp file, then rename it to the fixed path. Also write config.meta with the version and a timestamp.
5.  If anything fails, exit non-zero and log the error.
6.  Accept an optional version argument so SSM can override the tag.

Step 4: User data (fetch, then start the app)
Use Terraform's templatefile() to put the script contents into user data.
Linux:
1.  Write the script to /usr/local/bin/fetch-config.sh with cloud-init write_files. It stays on disk so SSM can call it later.
2.  Run it with set -e, so a failed fetch stops user data there and the app never starts.
3.  On success, run systemctl enable --now app. Because the service is now enabled, a reboot starts the app with the config file it last fetched.
Windows (in a <powershell> block):
1.  Write the script to C:\ProgramData\AppConfig\Fetch-Config.ps1.
2.  Run it, and stop on error.
3.  On success, set the service to Automatic and start it.

Step 5: Launch templates and blue/green ASGs
• In metadata_options, set http_tokens = "required" and instance_metadata_tags = "enabled".
• Set the appconfig tags, including the version, in tag_specifications.
• Create a blue ASG (version N) and a green ASG (version N+1) for each OS, each with an instance_refresh block.
Step 6: SSM document for live config
Create an aws_ssm_document of type Command, schema 2.2, with an optional version parameter and two steps:
• Linux: run fetch-config.sh, then send SIGHUP to the app or restart its service.
• Windows: run Fetch-Config.ps1, then Restart-Service.
Trigger it with aws ssm send-command, targeting by tag, with --max-concurrency 25% --max-errors 1.

Step 7: Tests (each on both operating systems)
1.  Clean boot: the endpoint shows the merged config values.
2.  Fetch failure: remove the IAM permission or use a bad version. The app doesn't start, and the error shows in the cloud-init log (Linux) or EC2Launch log (Windows).
3.  Environment change: edit the JSON, apply, bump the template version and run an instance refresh. The new values appear.
4.  Live change: edit, apply, then run the SSM document. The values change with no instance refresh. Time how long it takes.
5.  Opt-out: with appconfig-enabled=false, the script skips the fetch and the app runs on the base config only.
6.  Blue/green: blue shows version N and green shows N+1.
7.  Drift: after a live push, scale out by one. Check which version the new instance gets in pinned mode vs latest mode.

Step 8: Write up for the ADR
Record:
• boot fetch time and live push time
• how failures behaved
• the IAM policy
• whether Windows and Linux behaved the same
• your recommendation on pinned vs latest
Send it to the reviewer and Brian.

After the POC

These are the changes needed to turn the POC into the standard:
• Move the fetch out of user data into a systemd unit (Linux) and a startup task or service dependency (Windows), so the app's startup no longer depends on user data.
• Bake the scripts and units into the base AMI with Packer or Image Builder, so user data carries only tags and the version.
• Re-fetch on every boot, not just the first.
• Build the real Git-to-AppConfig pipeline, and have it update the launch template before each SSM push.
• Decide how secrets are handled, and how app teams migrate to the new standard.