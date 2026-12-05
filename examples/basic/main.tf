provider "aws" {
  region = "us-east-1"
}

module "site" {
  source = "../.."

  name    = "example"
  noindex = true
}

output "site_url" {
  value = module.site.site_url
}
