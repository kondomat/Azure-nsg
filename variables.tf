variable "subscription_id" {
  description = "8fb1eb89-b8df-4a2c-b939-0503fe01c6f6"
  type        = string
}

variable "location" {
  description = "aure region for resources"
  type        = string
  default     = "eastus"
}

variable "project_name" {
  description = "Short Prefix Stamped on every resource name."
  type        = string
  default     = "nsglab"
}

variable "admin_source_cidr" {
  description = "the only ip allowded to ssh"
  type        = string

  validation {
    condition     = var.admin_source_cidr != "0.0.0.0/0" && var.admin_source_cidr != "*"
    error_message = "Must be A Specific IP"
  }
}

variable "admin_username" {
  description = "admin username for ubuntu"
  type        = string
  default     = "azureadmin"
}

variable "ssh_public_key_path" {
  description = "path to ssh public key"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "vm_size" {
  description = "Standard_Bs is cheap"
  type        = string
  default     = "Standard_B1s"
}

variable "vnet_address_space" {
  description = "Private IP range"
  type        = string
  default     = "10.10.0.0/16"
}

variable "web_subnet_cidr" {
  description = "web Tier"
  type        = string
  default     = "10.10.2.0/24"
}

variable "app_subnet_cidr" {
  description = "App tier"
  type        = string
  default     = "10.10.3.0/24"
}

variable "flow_log_retention_days" {
  description = "days of logs"
  type        = number
  default     = 7
}

variable "log_analytics_retention_days" {
  description = "workspace retention"
  type        = number
  default     = 30
}

variable "traffic_analytics_interval_minutes" {
  description = "How often Traffic Aanalysis is done"
  type        = number
  default     = 60

  validation {
    condition     = contains([10, 60], var.traffic_analytics_interval_minutes)
    error_message = "10 or 60"
  }
}

variable "tags" {
  description = "labels on resource"
  type        = map(string)
  default = {
    project     = "nsg-flowlog-lab"
    environment = "dev"
    managed_by  = "terraform"
  }
}