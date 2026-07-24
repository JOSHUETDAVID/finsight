provider "github" {
  token = var.github_token
  owner = "JOSHUETDAVID"

}

provider "aws" {
  region = "us-east-1"
}