# FinSight

![CI](https://github.com/JOSHUETDAVID/finsight/actions/workflows/diferentes_os.yml/badge.svg)
![Python](https://img.shields.io/badge/python-3.12-blue)
![License](https://img.shields.io/badge/license-MIT-green)

Pipeline DataOps que ingesta la TRM (Tasa Representativa del Mercado COP/USD) desde la API de Datos Abiertos de Colombia, la persiste en Postgres y Parquet, y expone un agente conversacional para consultarla en lenguaje natural. Infraestructura AWS en migración progresiva hacia IaC con Terraform.

**Repo:** https://github.com/JOSHUETDAVID/finsight

---

## Arquitectura

```mermaid
flowchart LR
    A[API Socrata<br/>datos.gov.co] -->|JSON| B[Ingestion<br/>httpx + reintentos]
    B -->|datos crudos| C[Transformation<br/>Polars]
    B -->|datos crudos| D[Storage Postgres<br/>psycopg + UPSERT]
    C -->|DataFrame| E[Storage Parquet]
    F[main.py orquesta] --- B
    F --- C
    F --- D
    F --- E
    D -->|SELECT| G[Agent<br/>LangChain + Gemini]
    H[Usuario] -->|pregunta NL| G
    G -->|respuesta| H

    subgraph docker[Docker Compose]
        I[postgres:16<br/>healthcheck pg_isready]
        J[app<br/>multi-stage, no-root]
        J -->|depends_on<br/>service_healthy| I
    end

    subgraph aws["AWS (en progreso)"]
        K[ECR<br/>repo privado, creado manual]
        L[EC2 / próximo]
        M[CloudWatch / próximo]
    end
```

---

## Decisiones técnicas

| Decisión | Razón |
|---|---|
| Reintentos con backoff exponencial (1s, 2s, 4s…) en la ingesta | Socrata devuelve `503` ocasionalmente. El pipeline reintenta en vez de morir. |
| Validación de "HTTP 200 ≠ datos válidos" | Un `200 OK` con body vacío se trata como fallo. |
| `raise` ante errores agotados, no `return None` silencioso | Fail fast / fail loud. La excepción sube a `main.py`. |
| `INSERT ... ON CONFLICT (vigenciadesde) DO NOTHING` | Idempotencia: correr la ingesta N veces deja la base igual. |
| Consultas parametrizadas (`%s` + tupla) | Defensa contra inyección SQL. |
| Polars solo para transformación + Parquet, SQL crudo para Postgres | Separación de motores: Polars analítico, SQL operacional. |
| Multi-stage Docker (builder con `uv` + final mínima) | Imagen final sin `uv` ni herramientas de build. |
| `USER app` no-root + `useradd --create-home` | Reduce superficie de ataque si el contenedor se compromete. |
| `depends_on: service_healthy` + healthcheck con `pg_isready -d` | `app` arranca solo cuando Postgres acepta conexiones. |
| `uv sync --locked` en CI y Docker | Reproducibilidad: misma versión exacta en máquina, CI y producción. |
| Usuario IAM de deploy con permisos acotados (`AmazonEC2ContainerRegistryPowerUser`) | Least privilege: el usuario de deploy no puede crear ni borrar infraestructura de AWS. |
| Gobernanza del repo de GitHub como código (Terraform, provider `github`) | Branch protection, secrets y colaboradores versionados y reproducibles, no configuración manual en la UI. |

---

## Stack

- **Lenguaje:** Python 3.12
- **Datos:** Polars, Parquet
- **Base de datos:** PostgreSQL 16, psycopg v3
- **Agente:** LangChain, Gemini API
- **HTTP:** httpx (timeouts + reintentos manuales)
- **Contenedores:** Docker multi-stage, Docker Compose
- **CI:** GitHub Actions (lint con ruff + tests con pytest, matriz 3 SO × 3 Python)
- **Gestión de paquetes:** uv
- **IaC:** Terraform (gobernanza de GitHub ya en código; AWS en progreso)
- **Cloud:** AWS (ECR)

---

## Estructura

```
finsight/
├── src/
│   ├── ingestion/        descarga resiliente desde Socrata
│   ├── transformation/   cast de tipos + parseo de fechas con Polars
│   ├── storage/          Parquet (Polars) + Postgres (psycopg crudo)
│   └── agent/            agente LangChain con herramienta buscar_trm
├── tests/                pytest con configuración de pythonpath
├── data/                 Parquet generado (no versionado)
├── docs/                 demo del agente (GIF)
├── infra/                Terraform raíz: gobernanza de GitHub (repo, ruleset, secrets)
├── modules/
│   └── repo-estandar/    módulo Terraform reutilizable para configurar repos de GitHub
├── .github/workflows/    CI: lint + test en matriz
├── main.py               orquestación del pipeline
├── Dockerfile            multi-stage con uv, usuario no-root
├── docker-compose.yml    postgres + app + healthcheck
├── pyproject.toml        dependencias gestionadas por uv
└── uv.lock               lockfile reproducible
```

---

## Fuente de datos

- **Dataset:** `32sa-8pi3` en datos.gov.co (Socrata SODA API)
- **Endpoint:** `https://www.datos.gov.co/resource/32sa-8pi3.json`
- **Campos:** `valor` (NUMERIC), `unidad` (descartado), `vigenciadesde` y `vigenciahasta` (DATE)
- **Particularidad:** la TRM no se recalcula fines de semana ni festivos; un valor cubre un rango de fechas. La herramienta `buscar_trm(fecha)` filtra por rango con `WHERE vigenciadesde <= fecha AND vigenciahasta >= fecha`.

---

## Ejecución

```bash
git clone https://github.com/JOSHUETDAVID/finsight.git
cd finsight
cp .env.example .env        # llenar GEMINI_API_KEY y credenciales de Postgres
docker compose up -d --build
docker compose logs app
docker compose exec postgres psql -U app -d finsigth -c "SELECT COUNT(*) FROM trm;"
```

Salida esperada:

```
Datos guardados: 1000 registros
Pregunta: dime cuál fue la TRM del 15 de junio del 2026
Valor: 3475.72
Fecha desde que entró en vigencia: 2026-06-13
Fecha hasta que estuvo en vigencia: 2026-06-16
```

---

## Demo

![Agente respondiendo](docs/demo.gif)

---

## Cómo lo probé

### Idempotencia del UPSERT

```bash
docker compose up -d --build
docker compose exec postgres psql -U app -d finsigth -c "SELECT COUNT(*) FROM trm;"
# count: 1000

docker compose up -d --build --force-recreate app
docker compose exec postgres psql -U app -d finsigth -c "SELECT COUNT(*) FROM trm;"
# count: 1000  ← idéntico, ON CONFLICT DO NOTHING funcionó
```

### Resiliencia de la ingesta

```
Intento 1 falló: Server error '500 Server Error' for url ... Reintento en 1s
Datos guardados: 1000 registros
```

Socrata devolvió 500 en el primer intento; el backoff exponencial reintentó automáticamente y el pipeline continuó sin intervención.

### Tests unitarios

La transformación se valida con pytest en CI sobre 9 combinaciones (3 SO × 3 versiones de Python).

---

## Gobernanza del repositorio

Gestionada como código con Terraform (provider `integrations/github`, módulo `modules/repo-estandar`):

- **Branch protection en `main`** vía `github_repository_ruleset` — requiere pull request con al menos 1 reviewer aprobando. El admin puede bypassear.
- **Secrets de GitHub Actions** gestionados como recurso Terraform (`github_actions_secret`), no cargados manualmente en la UI.
- **CI obligatorio** — `lint` y `test` deben pasar antes de poder mergear a `main`.

---

## CI/CD

- **`lint`** — `ruff check` + `ruff format --check` en Ubuntu.
- **`test`** — pytest en matriz: `[ubuntu, macos, windows] × [3.12, 3.13, 3.14]`. `needs: lint`, `fail-fast: false`.
- Dependencias instaladas con `uv sync --locked` para reproducibilidad bit a bit con el `uv.lock`.

---

## Infraestructura AWS

**Estado actual — honesto:**

- [x] **ECR** — repositorio privado creado manualmente en la consola/CLI de AWS (immutable tags, scan on push). **Aún no representado en Terraform.**
- [ ] Módulo Terraform (`aws_ecr_repository`) para importar el ECR existente — en progreso.
- [ ] VPC + Security Groups.
- [ ] RDS (migrar Postgres de contenedor a instancia administrada).
- [ ] EC2 — despliegue real de FinSight.
- [ ] State remoto de Terraform (S3 + DynamoDB) — requisito previo a automatizar con CI.
- [ ] OIDC en GitHub Actions (sin access keys estáticas) — depende del punto anterior.
- [ ] CloudWatch (logs + alarma de EC2/RDS).
- [ ] Prometheus + Grafana en contenedor (métricas de aplicación, complementario a CloudWatch).

---

## Notas

Proyecto de aprendizaje deliberado: cada recurso de AWS se crea primero manualmente para entenderlo, y luego se codifica en Terraform (`terraform import` cuando el recurso ya existe). La práctica de Kubernetes y GitOps para este perfil se documenta en un repositorio separado: [k8s-practice-lab](https://github.com/JOSHUETDAVID/k8s-practice-lab) (kind + ArgoCD + RBAC + troubleshooting de incidentes).
