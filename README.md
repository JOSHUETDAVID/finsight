# FinSight

![CI](https://github.com/JOSHUETDAVID/finsight/actions/workflows/diferentes_os.yml/badge.svg)
![Python](https://img.shields.io/badge/python-3.12-blue)
![License](https://img.shields.io/badge/license-MIT-green)

Pipeline DataOps que ingesta la TRM (Tasa Representativa del Mercado COP/USD) desde la API de Datos Abiertos de Colombia, la persiste en Postgres y Parquet, y expone un agente conversacional para consultarla en lenguaje natural. Infraestructura provisionada en AWS con Terraform.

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

    subgraph aws[AWS - provisionado con Terraform]
        K[ECR<br/>repo privado, immutable tags]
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
| ECR creado manualmente primero, luego importado a Terraform | Patrón de migración: entender el recurso a mano antes de codificarlo como IaC. |
| Usuario IAM de deploy con permisos acotados (`AmazonEC2ContainerRegistryPowerUser`) | Least privilege: el usuario de deploy no puede crear ni borrar infraestructura. |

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
- **Cloud:** AWS (ECR), IaC con Terraform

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
├── infra/                Terraform: provisión de recursos AWS (ECR, próximo EC2/CloudWatch)
├── modules/
│   └── repo-estandar/    módulo Terraform reutilizable para repositorios ECR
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

- **Branch protection en `main`** — requiere pull request con al menos 1 reviewer aprobando. El admin puede bypassear (configurado a propósito para el flujo solo-dev).
- **GitHub Rulesets** — bloquea push directo a `main`, force-push y borrado de la rama.
- **Environments con aprobación manual** — los jobs de deploy en CI requieren aprobación manual antes de ejecutarse.
- **CI obligatorio** — `lint` y `test` deben pasar antes de poder mergear a `main`.

---

## CI/CD

- **`lint`** — `ruff check` + `ruff format --check` en Ubuntu.
- **`test`** — pytest en matriz: `[ubuntu, macos, windows] × [3.12, 3.13, 3.14]`. `needs: lint`, `fail-fast: false`.
- Dependencias instaladas con `uv sync --locked` para reproducibilidad bit a bit con el `uv.lock`.

---

## Infraestructura AWS (Terraform)

Metodología de "migración": cada recurso se crea primero manualmente para entenderlo, luego se codifica en `infra/` (importado con `terraform import` cuando ya existe).

- [x] **ECR** — repositorio privado, tags immutable, scan on push. Creado manualmente, ahora gestionado por Terraform (`infra/import.tf`).
- [x] Módulo reutilizable `modules/repo-estandar` para repositorios ECR.
- [ ] **EC2** — despliegue de FinSight en una instancia real.
- [ ] **CloudWatch** — logs y alarma básica sobre la instancia EC2.
- [ ] State remoto en S3 con locking en DynamoDB (hoy local).
- [ ] Migración de autenticación a OIDC en GitHub Actions (sin access keys estáticas).

---

## Roadmap

- [x] Pipeline DataOps: ingesta + transformación + Parquet + Postgres + agente.
- [x] Contenerización con Docker multi-stage.
- [x] Docker Compose con healthchecks.
- [x] CI con lint y tests en matriz.
- [x] Branch protection y environments en GitHub.
- [x] ECR provisionado manualmente y migrado a Terraform.
- [ ] EC2: despliegue real de FinSight.
- [ ] CloudWatch: logs y alarmas.
- [ ] State remoto (S3 + DynamoDB).
- [ ] OIDC para CI/CD sin credenciales estáticas.

**Nota:** la práctica de Kubernetes y GitOps para este perfil se documenta en un repositorio separado: [k8s-practice-lab](https://github.com/JOSHUETDAVID/k8s-practice-lab) (kind + ArgoCD + RBAC + troubleshooting de incidentes).
