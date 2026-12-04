provider "azurerm" {
  features {}

  # Uses the Azure CLI session. Set ARM_SUBSCRIPTION_ID if you have more than one subscription.
  use_cli         = true
  subscription_id = var.subscription_id
}