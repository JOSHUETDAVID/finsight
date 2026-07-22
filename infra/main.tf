module "finsight" {
  source          = "../modules/repo-estandar"
  repo_nombre     = "finsight"
  description     = "Pipeline DataOps de la TRM colombiana: API → Polars → Parquet + PostgreSQL, dockerizado con CI/CD e IaC."
  secreto_actions = {}
}