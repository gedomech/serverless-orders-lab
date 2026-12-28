variable "env" {
  description = "dev, staging or prod. Drives names and a few safer-in-prod defaults."
  type        = string
  validation {
    condition     = contains(["dev", "staging", "prod"], var.env)
    error_message = "env must be dev, staging or prod."
  }
}

variable "app" {
  description = "Name prefix. Must match the bootstrap's app variable (the deploy role only manages <app>-*)."
  type        = string
  default     = "orders"
}

variable "lambda_zip_path" {
  description = "Path to the zip built by scripts/build_lambda.py (the SAME bytes are promoted dev -> staging -> prod)."
  type        = string
}

variable "permissions_boundary_arn" {
  description = "Boundary created by the bootstrap. Every role in this module carries it."
  type        = string
}

variable "log_level" {
  description = "Lambda application log level."
  type        = string
  default     = "INFO"
  validation {
    condition     = contains(["DEBUG", "INFO", "WARNING", "ERROR"], var.log_level)
    error_message = "log_level must be DEBUG, INFO, WARNING or ERROR."
  }
}

variable "sfn_log_level" {
  description = "Step Functions execution log level: ALL in dev for learning, ERROR in prod."
  type        = string
  default     = "ERROR"
  validation {
    condition     = contains(["ALL", "ERROR", "FATAL", "OFF"], var.sfn_log_level)
    error_message = "sfn_log_level must be ALL, ERROR, FATAL or OFF."
  }
}

variable "log_retention_days" {
  type    = number
  default = 14
}

variable "event_source" {
  description = "EventBridge 'source' of incoming orders. The workflow publishes as <event_source>.workflow."
  type        = string
  default     = "lab.orders"
}
