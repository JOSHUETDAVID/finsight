variable "repo_nombre" {
  type = string
  description = "nombre del repo"
  
}


variable "visibility" {
  type = string
  default = "public"
  description = "visibilidad del repo"
}

variable "colabradores_repo" {
  type = set(string)
  default = []
  
}

variable "secreto_actions" {
  type = map(string)
  sensitive = true
  description = "secretos actions"
}


variable "description" {
  type = string
  default = ""
  description = "Descripción del repositorio"
}