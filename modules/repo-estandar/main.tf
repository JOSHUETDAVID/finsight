resource "github_repository" "this" {
  name         = var.repo_nombre
  description  = var.description        # ← nuevo: evita que se borre
  visibility   = var.visibility
  auto_init    = true
  has_issues   = true
  has_projects = true                    # ← nuevo: mantiene la pestaña activa
  has_wiki     = true                    # ← nuevo: mantiene la pestaña activa
}

resource "github_repository_ruleset" "this" {
  name = "proteccion ${var.repo_nombre}"
  repository = github_repository.this.name
  target = "branch"
  enforcement = "active"
  

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }
  }

  rules {
    pull_request {
      required_approving_review_count = 1
      
    }
  }

  bypass_actors {
   actor_id = 5 # Admin — bypassea el requisito de review (flujo solo-dev)
   actor_type = "RepositoryRole" 
   bypass_mode = "always"
  }  

}


resource "github_actions_secret" "this" {
  for_each        = nonsensitive(toset(keys(var.secreto_actions)))
  repository      = github_repository.this.name
  secret_name     = each.key
  value           = var.secreto_actions[each.key]
}

resource "github_repository_collaborator" "this" {
  for_each = var.colabradores_repo
  repository = github_repository.this.name
  username = each.value
  permission = "pull"
}

