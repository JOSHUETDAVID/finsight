module "finsight" {
  source = "../modules/repo-estandar"
  secreto_actions = {
    docker_hub_token = var.DOCKER_HUB_TOKEN
    docker_hub_username = var.DOCKER_HUB_USENAME
  }
  repo_nombre = "finsight"
}