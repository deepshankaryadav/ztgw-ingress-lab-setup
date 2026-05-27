variable "project_name" {
  description = "Project name used in resource naming"
  type        = string
}

variable "environment" {
  description = "Deployment environment (e.g. dev, prod)"
  type        = string
}

variable "suffix" {
  description = "Random suffix appended to resource names for uniqueness"
  type        = string
}

variable "tags" {
  description = "Extra tags applied to created resources"
  type        = map(string)
  default     = {}
}

variable "private_key_path" {
  description = "Local filesystem path where the generated private key is written"
  type        = string
  default     = "./ssh_key"
}
