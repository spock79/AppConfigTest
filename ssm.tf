# Live push: fetch again, then reload or restart. A failed fetch leaves the app as it was.
resource "aws_ssm_document" "apply" {
  name            = "appconfig-poc-apply"
  document_type   = "Command"
  document_format = "JSON"

  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Fetch config from AppConfig and apply it to the test app"
    parameters = {
      version = {
        type           = "String"
        description    = "Config version (pinned mode only). Empty uses the instance tag."
        default        = ""
        allowedPattern = "^[0-9]*$"
      }
    }
    mainSteps = [
      {
        action       = "aws:runShellScript"
        name         = "applyLinux"
        precondition = { StringEquals = ["platformType", "Linux"] }
        inputs = {
          runCommand = [
            "set -e",
            "/usr/local/bin/fetch-config.sh '{{ version }}'",
            "systemctl reload app",
          ]
        }
      },
      {
        action       = "aws:runPowerShellScript"
        name         = "applyWindows"
        precondition = { StringEquals = ["platformType", "Windows"] }
        inputs = {
          runCommand = [
            "$ErrorActionPreference = 'Stop'",
            "& 'C:\\ProgramData\\AppConfig\\Fetch-Config.ps1' -Version '{{ version }}'",
            "if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }",
            "Restart-Service app",
          ]
        }
      },
    ]
  })
}
