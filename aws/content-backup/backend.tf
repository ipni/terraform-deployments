terraform {
  backend "s3" {
    bucket       = "ipni-terraform-state"
    key          = "aws/content-backup/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true
  }
}
