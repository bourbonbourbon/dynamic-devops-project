variable "subscription_id" {
  description = "Azure subscription ID."
  type        = string
}

variable "location" {
  description = "Azure region, for example uksouth or centralindia."
  type        = string
}

variable "prefix" {
  description = "Short prefix for resource names. Lowercase letters and numbers only."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]{3,10}$", var.prefix))
    error_message = "prefix must be 3 to 10 lowercase letters or digits."
  }
}

variable "node_vm_size" {
  description = "VM size for the user node pool."
  type        = string
  default     = "Standard_D2as_v6"
}

variable "node_count" {
  description = "Number of nodes in the user node pool."
  type        = number
  default     = 1
}

variable "system_node_count" {
  description = "Number of nodes in the system node pool."
  type        = number
  default     = 1
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}