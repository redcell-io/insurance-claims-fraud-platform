module "instance" {
  source = "../../../modules/aws-single-instance"

  ssh_public_key          = var.ssh_public_key
  ssh_allowed_cidr        = var.ssh_allowed_cidr
  rest_allowed_cidr       = var.rest_allowed_cidr
  prometheus_allowed_cidr = var.prometheus_allowed_cidr
  console_allowed_cidr    = var.console_allowed_cidr
  display_name_prefix     = var.display_name_prefix
  common_tags             = var.common_tags
  instance_type           = var.instance_type
  vpc_cidr                = var.vpc_cidr
  subnet_cidr             = var.subnet_cidr
  availability_zone       = var.availability_zone
  ocir_region_key         = var.ocir_region_key
  ocir_namespace          = var.ocir_namespace
  ocir_username           = var.ocir_username
  ocir_auth_token         = var.ocir_auth_token
}
