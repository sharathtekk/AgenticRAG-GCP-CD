<#
.SYNOPSIS
    Port-forward the Gradio service on GKE to localhost for testing.
.NOTES
    Story 6.5: added to open Gradio with one command, after checking tools, login, cluster and port.
.EXAMPLE
    .\gradio-forward.ps1
.EXAMPLE
    .\gradio-forward.ps1 -Project <project-id>
.EXAMPLE
    .\gradio-forward.ps1 -CheckOnly
.EXAMPLE
    .\gradio-forward.ps1 -Install -LocalPort 8080
#>
[CmdletBinding()]
param(
    [string]$Project     = '',            # default: current gcloud project
    [string]$Region      = 'us-central1',
    [string]$Zone        = 'a',           # suffix: us-central1-a
    [string]$Cluster     = 'arxiv',
    [string]$Namespace   = 'arxiv',
    [string]$Service     = 'gradio',
    [int]$ServicePort    = 7861,
    [int]$LocalPort      = 7861,
    [switch]$Install,     # install missing tools and log in if needed
    [switch]$CheckOnly    # run the checks, do not start forwarding
)

$location = "$Region-$Zone"

function Stop-WithError([string]$Message) {
    Write-Host "ERROR: $Message" -ForegroundColor Red
    exit 1
}

function Test-Tool([string]$Name) {
    [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

# 1. gcloud CLI
if (-not (Test-Tool 'gcloud.cmd')) {
    if (-not $Install) {
        Stop-WithError "gcloud not found. Re-run with -Install, or see https://cloud.google.com/sdk/docs/install"
    }
    if (-not (Test-Tool 'winget')) { Stop-WithError "winget not found. Install the Google Cloud CLI manually." }
    winget install --id Google.CloudSDK -e
    Stop-WithError "Open a new terminal so gcloud is on PATH, then run this script again."
}

# Project: -Project, or else the current gcloud project
if (-not $Project) { $Project = gcloud.cmd config get-value project }
if (-not $Project -or $Project -eq '(unset)') {
    Stop-WithError "No project set. Pass -Project, or run: gcloud config set project <project-id>"
}
Write-Host "Project: $Project"
$context = "gke_${Project}_${location}_${Cluster}"

# 2. kubectl and the GKE auth plugin (gcloud components may need an Administrator terminal)
foreach ($tool in 'kubectl', 'gke-gcloud-auth-plugin') {
    if (-not (Test-Tool $tool)) {
        if (-not $Install) {
            Stop-WithError "$tool not found. Re-run with -Install, or run: gcloud components install $tool"
        }
        gcloud.cmd components install $tool --quiet
        if ($LASTEXITCODE -ne 0 -or -not (Test-Tool $tool)) {
            Stop-WithError "Could not install $tool. Try an Administrator terminal, then open a new one."
        }
    }
}

# 3. Google Cloud login
$null = gcloud.cmd auth print-access-token
if ($LASTEXITCODE -ne 0) {
    if (-not $Install) { Stop-WithError "Not logged in. Run: gcloud auth login" }
    gcloud.cmd auth login
    if ($LASTEXITCODE -ne 0) { Stop-WithError "Login failed." }
}

# 4. kubectl context (fetched if missing; your current context is restored)
if ((kubectl config get-contexts -o name) -notcontains $context) {
    Write-Host "Fetching credentials for $context ..."
    $previous = kubectl config current-context
    gcloud.cmd container clusters get-credentials $Cluster --zone $location --project $Project
    if ($LASTEXITCODE -ne 0) { Stop-WithError "Could not get cluster credentials." }
    if ($previous) { $null = kubectl config use-context $previous }
}

# 5. Namespace and service reachable
$null = kubectl --context $context -n $Namespace get svc $Service --request-timeout=20s
if ($LASTEXITCODE -ne 0) {
    Stop-WithError "Cannot reach svc/$Service in namespace $Namespace. Check the cluster, your network and permissions."
}

# 6. Local port free
if (Get-NetTCPConnection -LocalPort $LocalPort -State Listen -ErrorAction SilentlyContinue) {
    Stop-WithError "Port $LocalPort is already in use. Use -LocalPort <other port>."
}

Write-Host "All checks passed." -ForegroundColor Green
if ($CheckOnly) { exit 0 }

Write-Host "Gradio: http://localhost:$LocalPort   (Ctrl+C to stop)" -ForegroundColor Cyan
kubectl --context $context -n $Namespace port-forward "svc/$Service" "${LocalPort}:${ServicePort}"
exit $LASTEXITCODE
