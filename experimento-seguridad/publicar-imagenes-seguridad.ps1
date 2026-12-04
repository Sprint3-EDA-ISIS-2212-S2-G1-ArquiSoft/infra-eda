# Construye y sube a Docker Hub las 4 imagenes del experimento de seguridad (ASR Charlie).
# Uso (desde la carpeta raiz "Sprint 3"):
#   .\infra-eda\experimento-seguridad\publicar-imagenes-seguridad.ps1 -DockerHubUser TU_USUARIO
param(
  [Parameter(Mandatory = $true)]
  [string]$DockerHubUser,
  [string]$Tag = "eda-seguridad"
)

$ErrorActionPreference = "Stop"

foreach ($repo in @("ms-siniestros", "ms-terceros", "ms-auditoria")) {
  $img = "$DockerHubUser/${repo}:$Tag"
  Write-Host "`n==> Building $img (linux/amd64)..." -ForegroundColor Cyan
  docker build --platform linux/amd64 -t $img $repo
  Write-Host "==> Pushing $img..." -ForegroundColor Green
  docker push $img
}

$toolsImg = "$DockerHubUser/solventa-seguridad-tools:$Tag"
Write-Host "`n==> Building $toolsImg (linux/amd64)..." -ForegroundColor Cyan
docker build --platform linux/amd64 -f infra-eda/experimento-seguridad/Dockerfile.tools -t $toolsImg .
Write-Host "==> Pushing $toolsImg..." -ForegroundColor Green
docker push $toolsImg

Write-Host "`nListo! 4 imagenes publicadas con tag :$Tag para $DockerHubUser" -ForegroundColor Yellow
