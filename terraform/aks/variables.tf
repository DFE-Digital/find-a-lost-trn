variable "app_environment" {
  type        = string
  description = "Environment name in full e.g development"
}

variable "app_key_vault" {
  default     = null
  description = "app kv name"
}

variable "file_environment" {
  type        = string
  description = "AKS environment name e.g dev"
}

variable "app_suffix" {
  type        = string
  default     = ""
  description = "App suffix"
}

variable "azure_resource_prefix" {
  type        = string
  description = "Standard resource prefix. Usually s189t01 (test) or s189p01 (production)"
}

variable "cluster" {
  type        = string
  description = "AKS cluster where this app is deployed. Either 'test' or 'production'"
}

variable "config_short" {
  type        = string
  description = "Short name of the environment configuration, e.g. dv, pp, pd..."
}

variable "deploy_azure_backing_services" {
  type        = string
  default     = true
  description = "Deploy real Azure backing services like databases, as opposed to containers inside of AKS"
}

variable "enable_logit" { default = false }

variable "enable_monitoring" {
  type        = bool
  default     = false
  description = "Enable monitoring and alerting"
}
variable "postgres_enable_high_availability" {
  default = false
}
variable "postgres_flexible_server_sku" {
  default = "B_Standard_B1ms"
}
variable "azure_maintenance_window" {
  default = null
}

variable "enable_postgres_ssl" {
  default     = true
  description = "Enforce SSL connection from the client side"
}

variable "namespace" {
  type        = string
  description = "AKS namespace where this app is deployed"
}

variable "service_short" {
  type        = string
  description = "Short name to identify the service. Up to 6 charcters."
}

variable "replicas" {
  default = 1
  type    = number
}

variable "memory_max" {
  default     = "1Gi"
  type        = string
  description = "Max memory size"
}

variable "worker_replicas" {
  default = 1
  type    = number
}

variable "worker_memory_max" {
  default     = "1Gi"
  type        = string
  description = "Max memory size of worker"
}

variable "gov_uk_host_names" {
  default = []
  type    = list(any)
}

# Without this, every deploy resets the ingress to the app, including a deploy
# made while the maintenance page is up
variable "send_traffic_to_maintenance_page" {
  type        = bool
  default     = false
  description = "Keep the ingress on the maintenance page through a deploy. Only set it while maintenance is enabled, or the ingress has no service to send traffic to"
}

variable "app_docker_image" {
  description = "image name and version "
}

variable "deploy_redis" {
  default     = true
  description = "whether Deploy redis or not"
}

variable "deploy_postgres" {
  default     = true
  description = "whether Deploy postgres or not"
}

variable "key_vault_name" {
  default     = null
  description = "the name of the key vault to get postgres and redis"
}

variable "key_vault_resource_group" {
  default     = null
  description = "the name of the key vault resorce group"
}

variable "inf_vault_name" {
  default     = null
  description = "infrastructure kv name"
}

variable "azure_enable_backup_storage" {
  default = false
}

variable "review_url_db_name" {
  default     = null
  description = "the name of the secret storing review db url"
}

variable "review_url_redis_name" {
  default     = null
  description = "the name of the secret storing review redis url"
}

# StatusCake variables
variable "statuscake_alerts" {
  type    = map(any)
  default = {}
}

variable "api_token" { default = "" }

variable "run_as_non_root" {
  type        = bool
  default     = true
  description = "Whether to enforce that containers must run as non-root user"
}

# Analytics: dfe-analytics request events and Airbyte database replication

variable "enable_dfe_analytics_federated_auth" {
  type        = bool
  default     = false
  description = "Create the Google Cloud resources for request events and give the worker federated access to them"
}

variable "pg_airbyte_enabled" {
  type        = bool
  default     = false
  description = "Enable logical replication on Postgres for Airbyte. Restarts the database server several times"
}

# wal_threshold is read by the database-replication-monitor workflow, not by terraform
variable "wal_threshold" {
  default     = null
  description = "WAL size in bytes above which the monitor workflow drops the Airbyte replication slot"
}

variable "airbyte_enabled" {
  type        = bool
  default     = false
  description = "Create the Airbyte source, destination and connection that replicate the database to BigQuery"

  validation {
    condition     = !var.airbyte_enabled || var.pg_airbyte_enabled
    error_message = "airbyte_enabled needs pg_airbyte_enabled: Airbyte reads changes through Postgres logical replication."
  }

  # The gem tags the hidden columns using the request events credentials
  validation {
    condition     = !var.airbyte_enabled || var.enable_dfe_analytics_federated_auth
    error_message = "airbyte_enabled needs enable_dfe_analytics_federated_auth, otherwise PII columns reach BigQuery without the hidden policy tag."
  }
}

variable "airbyte_connection_status" {
  type        = string
  default     = "inactive"
  description = "Airbyte connection status, either active or inactive"

  validation {
    condition     = contains(["active", "inactive"], var.airbyte_connection_status)
    error_message = "airbyte_connection_status must be active or inactive."
  }
}

variable "airbyte_environment" {
  type        = string
  default     = null
  description = "Shorter environment name for Airbyte resources, whose names have length limits. Defaults to the environment name"

  # GCP service account IDs are at most 30 characters, and the airbyte module
  # names its account airbyte-wif-<service_short>-<environment>
  validation {
    condition = !var.airbyte_enabled || length(
      "airbyte-wif-${var.service_short}-${coalesce(var.airbyte_environment, "${var.app_environment}${var.app_suffix}")}"
    ) <= 30
    error_message = "The Airbyte service account name is over 30 characters; set airbyte_environment to a shorter environment name."
  }
}
