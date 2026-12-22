variable "region" {
  type        = string
  description = "AWS region"
  default     = "us-east-1"
}

variable "allowed_cidr" {
  type        = string
  description = "CIDR allowed to reach the app on port 8080, for example your IP with /32"
}

variable "blue_version" {
  type        = number
  description = "Config version tagged on the blue instances (used in pinned mode)"
  default     = 1
  validation {
    condition     = var.blue_version >= 1
    error_message = "blue_version must be 1 or higher."
  }
}

variable "green_version" {
  type        = number
  description = "Config version tagged on the green instances (used in pinned mode)"
  default     = 1
  validation {
    condition     = var.green_version >= 1
    error_message = "green_version must be 1 or higher."
  }
}

variable "config_mode" {
  type        = string
  description = "pinned: fetch the tagged version. latest: fetch what is deployed."
  default     = "pinned"
  validation {
    condition     = contains(["pinned", "latest"], var.config_mode)
    error_message = "config_mode must be pinned or latest."
  }
}

variable "appconfig_enabled" {
  type        = bool
  description = "false makes instances run on base.json only"
  default     = true
}

variable "releases_dir" {
  type        = string
  description = "Folder of release files (tests override it)"
  default     = "config/releases"
}

variable "winsw_sha256" {
  type        = string
  description = "SHA-256 of the WinSW v2.12.0 x64 release"
  default     = "05b82d46ad331cc16bdc00de5c6332c1ef818df8ceefcd49c726553209b3a0da"
}
