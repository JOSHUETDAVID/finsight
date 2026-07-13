variable "github_token" {
  type = string
  sensitive = true
  description = "GitHub token for authentication"
}

variable "DOCKER_HUB_TOKEN" {
  type = string
  sensitive = true 
  description = "Docker Hub token for authentication"
}

variable "DOCKER_HUB_USENAME" {
  type = string
  description = "Docker Hub username"
}